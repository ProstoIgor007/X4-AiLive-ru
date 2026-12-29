-- aic_history.lua - FULL-HISTORY CONVERSATION RAG (#507, SPEC-501 Part C).
--
-- Before this, a conversation card kept 8 turns (4 exchanges) and DELETED the rest: an officer could not recall
-- what the player said 9 lines ago unless it had been promoted to an "important" memory. Bannerlord AI Influence
-- v6.0.2 (ConversationRagService, reverse-engineered 2026-10-22) keeps the whole history and retrieves from it:
-- 6-line chunks, a recent tail plus the top 5 older chunks, BM25 + embeddings fused by reciprocal-rank fusion
-- (k = 60), embeddings computed in the background, BM25 alone on a cache miss. This is that design on our wire:
--
--   ARCHIVE   turns trimmed off the 8-turn tail are appended here instead of deleted. Lines are chunked 6 to a
--             chunk; chunks live in PAGE cards (aic_hist_<token>_<n>, 3 chunks each) plus an INDEX card
--             (aic_hist_<token>). Pages are sized under ~6 KB, the largest card the Lua->MD wire has carried
--             in game (6.3 KB); a bigger single string is unproven, so it is not assumed. 40 pages per NPC
--             (~720 lines); the oldest page is dropped past that, and the drop is logged.
--   EMBED     each new chunk is embedded ONCE, when archived, off the reply path (int8 vectors, as #226).
--   RETRIEVE  per chat turn: BM25 over the last 3 lines as the query, cosine against the player-line vector
--             RoleRAG already computed this turn (no extra call), RRF, top 5, injected oldest first.
--
-- Its own file (aic_uix.lua is past the editor limit). Loaded after aic_uix.lua; uses AI_Influence.LoadCard /
-- StoreCard / Embed / QuantizeVec / DequantizeVec / Cosine at runtime.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][HIST] " .. tostring(msg)) end
end

local CHUNK_LINES = 6
local CHUNKS_PER_PAGE = 3
local MAX_PAGES = 1000000   -- EVERYTHING, the default since 1210 (#271, Ken 2026-12-22: nothing said is ever dropped; it was 160 pages, about 2,900 lines); the live cap is AI_Influence.HistDepthPages() (#880 SETTINGS > SOCIAL "Memory depth")
-- #880 Memory depth LIGHT / STANDARD / DEEP / EVERYTHING: how far back a person's archive reaches (pages of 3 chunks x 6 lines)
AI_Influence.HIST_DEPTH_PAGES = { 20, 40, 80, MAX_PAGES }
function AI_Influence.HistDepthPages()
    return AI_Influence.HIST_DEPTH_PAGES[math.max(1, math.min(4, tonumber(AI_Influence.MEM_DEPTH) or 4))] or MAX_PAGES
end
-- #880 Long memory: 0 OFF (no archive search, no embedding calls), 1 KEYWORD (words only, no API cost), 2 FULL (+ embeddings)
function AI_Influence.LongMemory() return math.max(0, math.min(2, tonumber(AI_Influence.LONG_MEMORY) or 2)) end
local LRU_MAX = 8    -- #880 at most this many people's archives held in memory (least recently used out)
local LINE_MAX = 400   -- 1210: was 260, which cut the end off longer answers; six such lines still fit BLOCK_MAX
local TOP_K = 5
local RRF_K = 60
local BM25_K1, BM25_B = 1.5, 0.75
local BLOCK_MAX = 3600   -- 1210: was 2600; grown with LINE_MAX, so as many old moments come back as before
-- #884 m7 RELEVANCE FLOORS. Below them the archive ABSTAINS (and logs it): it used to rank every chunk with any score above
-- 0 and fill all TOP_K slots whatever the query, so FULL sent ~2 KB of unrelated history every turn. Each floor is read off
-- its own scorer's scale:
--   cosine  256 dims, int8 (#226). The embed request names NO model (Player2 uses the player's own pick - aic_uix.lua
--           AI_Influence.Embed); the #226 probe saw text-embedding-3-small. For that model two unrelated lines sit around
--           0.1-0.25 and a line on the same matter around 0.4 and up (its published behaviour, NOT yet measured on our
--           chunks - the recall log prints the best cosine every turn, to tune COS_FLOOR from). Another model's scale
--           differs: higher, the floor does less; lower, FULL leans on its BM25 channel.
--   BM25    AI_Influence.BM25Floor(N), below: it scales with the archive.
local COS_FLOOR = 0.30
-- #884 Recall focus (SETTINGS > SOCIAL "Recall focus"): STRICT raises both floors (only what plainly touches the talk comes
-- back), LOOSE lowers them (more of the past, some of it beside the point). NORMAL = the floors above, unchanged.
local FOCUS = { { cos = 0.40, bm = 1.25 }, { cos = COS_FLOOR, bm = 1.0 }, { cos = 0.20, bm = 0.6 } }
function AI_Influence.RecallFocus() return math.max(1, math.min(3, math.floor(tonumber(AI_Influence.RECALL_FOCUS) or 2))) end
local function focusOf() return FOCUS[AI_Influence.RecallFocus()] end
-- RAG-GATE-1 (review agent 2026-11-17, #884): pure - a chunk's text with every archived memory above this turn's trust tier taken
-- out (aic_memkeep.lua writes "Memory (hour N; gK; ...): ..."; K > tier is withheld, as direct recall withholds it). Lines
-- archived before 699 carry no gate and stay. -> visible text, number of lines withheld
function AI_Influence.HistGateText(t, tier)
    t = tostring(t or ""); tier = tonumber(tier) or 0
    if not t:find("; g%d") then return t, 0 end
    local keep, cut = {}, 0
    for line in (t .. "\n"):gmatch("([^\n]*)\n") do
        local g = tonumber(line:match("^Memory %(hour %d+; g(%d+)"))
        if g and g > tier then cut = cut + 1 else keep[#keep + 1] = line end
    end
    return table.concat(keep, "\n"), cut
end
AI_Influence.HIST = { CHUNK_LINES = CHUNK_LINES, CHUNKS_PER_PAGE = CHUNKS_PER_PAGE, MAX_PAGES = MAX_PAGES, TOP_K = TOP_K,
    COS_FLOOR = COS_FLOOR }
-- #59 PERF-8 FIX #3: incremental full-history recall bounds when FrameWork pacing is armed
AI_Influence.HIST_RECALL_CHUNK_STEP = AI_Influence.HIST_RECALL_CHUNK_STEP or CHUNKS_PER_PAGE
AI_Influence.HIST_RECALL_BUDGET_MS = AI_Influence.HIST_RECALL_BUDGET_MS or 2.0

local function histPaced()
    return AI_Influence._frameWorkPaced == true and type(AI_Influence.FrameWorkEnqueue) == "function"
end
local function histClock()
    local fn = AI_Influence._frameBudgetClock
    if type(fn) == "function" then return fn() end
    local sc = package and package.loaded and package.loaded["socket.core"]   -- 1212: X4 has no os.clock; without this the time limit measured nothing
    if type(sc) == "table" and type(sc.gettime) == "function" then return tonumber(sc.gettime()) or 0 end
    if os and os.clock then return os.clock() end
    return 0
end

-- ---------------------------------------------------------------- pure functions (histgate_test.py)

local STOP = {}
for w in ("the and you your for are was were with that this have has had not but she her his him they them "
    .. "their what when where which who will would could should can about from into onto then than there here "
    .. "our out all any one get got just like now how its it's i'm i'll you're we're let me yes no too very"):gmatch("%S+") do
    STOP[w] = true
end

-- 1210 (#271): one word, whatever its form. Measured on 20,000 lines with 12 facts hidden in them: asked in other forms ("songs" for
-- "song", "mum" for "mother", "stolen" for "stole") words alone found 6. Same root -> same word, on both sides of the search.
local SAME = {}
for line in ([[mother mum mom mama mummy mommy
father dad daddy papa
brother sibling bro
sister sis
wife spouse husband
child kid son daughter children kids
steal stole stolen theft thief
afraid scared terrified fear frightened scary terror
drown drowned drowning swim swimming swam
die dying died dead death
promise swore swear vow
love loved adore
like enjoy favourite favorite prefer
hate loathe despise detest
sing sang sung song singing
drink drank drunk
fight fought battle
buy bought purchase
sell sold
teach taught learn learnt
speak spoke spoken talk
write wrote written
give gave given gift present
lose lost loss
leave left gone
kill killed slain
hurt wound wounded injury injured
burn burnt burned
marry married marriage wedding wed
home house
begin began begun start
child childhood young
grandmother grandma gran nana
grandfather grandpa grandad
doctor medic physician
garden grow grew grown
name called call]]):gmatch("[^\n]+") do
    local root = line:match("%a+")
    for w in line:gmatch("%a+") do if not SAME[w] then SAME[w] = root end end
end
local function rootOf(w)
    if w:find("%d") then return w end
    if SAME[w] then return SAME[w] end
    if #w > 4 then
        local r = w:match("^(.+)ies$") if r then w = r .. "y"
        elseif w:find("[sxz]es$") or w:find("[cs]hes$") then w = w:sub(1, -3)
        elseif w:find("s$") and not w:find("[su]s$") and not w:find("is$") then w = w:sub(1, -2) end
        if SAME[w] then return SAME[w] end
    elseif #w == 4 and w:find("[^sui]s$") then w = w:sub(1, -2) end
    for _, e in ipairs({ "ing", "ed", "er", "ly" }) do
        if #w >= #e + 4 and w:sub(-#e) == e then
            w = w:sub(1, -#e - 1)
            if w:find("([^lsz])%1$") then w = w:sub(1, -2) end
            break
        end
    end
    if SAME[w] then return SAME[w] end
    if #w > 4 and w:find("e$") then w = w:sub(1, -2) end
    return SAME[w] or w
end
AI_Influence.WordRoot = rootOf
-- words of 3+ letters/digits, lower-cased, minus stopwords, each as its root; ship IDs (ABC-123) kept whole
function AI_Influence.HistTokenize(s)
    local out = {}
    s = tostring(s or "")
    for id in s:gmatch("%f[%w](%u%u%u%-%d%d%d)%f[%W]") do out[#out + 1] = id:lower() end
    for w in s:lower():gmatch("[%w']+") do
        w = w:gsub("'s$", ""):gsub("'", "")
        if #w >= 3 and not STOP[w] then out[#out + 1] = rootOf(w) end
    end
    return out
end

-- one stored turn -> one archive line
function AI_Influence.HistLine(turn)
    if type(turn) ~= "table" then return nil end
    local t = tostring(turn.text or ""):gsub("%s+", " ")
    if not t:find("%S") then return nil end
    local who = (turn.role == "user") and "Player" or "You"
    return (who .. ": " .. t):sub(1, LINE_MAX)
end
-- 1210: a long line is kept whole - split at a word into as many archive lines as it needs, each with its own head (the end of a
-- long answer was cut off and gone)
function AI_Influence.HistSplit(head, t, max)
    local out, room = {}, math.max(40, (max or LINE_MAX) - #head)
    t = tostring(t or ""):gsub("%s+", " ")
    while #t > room do
        local cut = room
        for i = room, math.floor(room / 2), -1 do if t:sub(i, i) == " " then cut = i break end end
        if cut == room then while cut > 1 and (t:byte(cut + 1) or 0) >= 128 and (t:byte(cut + 1) or 0) < 192 do cut = cut - 1 end end
        out[#out + 1] = head .. (t:sub(1, cut):gsub("%s+$", ""))
        t = t:sub(cut + 1)
    end
    if t:find("%S") then out[#out + 1] = head .. t end
    return out
end

-- pending lines -> full chunks (CHUNK_LINES each) + the lines still waiting
function AI_Influence.ChunkLines(pend)
    local chunks, rest = {}, {}
    local n = #(pend or {})
    local full = n - (n % CHUNK_LINES)
    for i = 1, full, CHUNK_LINES do
        local c = {}
        for j = i, i + CHUNK_LINES - 1 do c[#c + 1] = pend[j] end
        chunks[#chunks + 1] = table.concat(c, "\n")
    end
    for i = full + 1, n do rest[#rest + 1] = pend[i] end
    return chunks, rest
end

-- BM25 over the chunk texts -> list of chunk indices, best first (only chunks with a nonzero score; given `floor`, only
-- chunks scoring MORE than it - #884). info (optional table) receives best = the top raw score and low = how many chunks
-- matched some word yet stayed at or under the floor.
-- #880 each chunk's term counts are computed once and reused (bog-down: every turn re-tokenized the whole archive, cost growing
-- with its depth). Bounded: past 6,000 distinct chunks the cache starts over. AI_Influence._histWork counts the work for the gate.
local TOKC, TOKN = {}, 0
AI_Influence._histWork = AI_Influence._histWork or { tokenized = 0, dequantized = 0 }
local function termsOf(t)
    local r = TOKC[t]
    if r then return r end
    if TOKN >= 60000 then TOKC, TOKN = {}, 0 end   -- 1210: was 6,000; an archive past that was read again word by word on every line
    local tf, len = {}, 0
    for _, w in ipairs(AI_Influence.HistTokenize(t)) do tf[w] = (tf[w] or 0) + 1; len = len + 1 end
    r = { tf = tf, len = len }
    TOKC[t], TOKN = r, TOKN + 1
    AI_Influence._histWork.tokenized = AI_Influence._histWork.tokenized + 1
    return r
end
-- #884 m7 the BM25 relevance floor. A chunk must OUT-SCORE one hit, in an average-length chunk, on a word that MORE than
-- half the archive uses: classic BM25 (Robertson-Sparck Jones idf) scores such a word below zero - it is no evidence -
-- and this scorer's "1 +" idf gives it log(1 + (N - h + 0.5) / (h + 0.5)), h = floor(N / 2) + 1 (the one-hit weight
-- (k1 + 1) / (1 + k1) is 1). Read off the scorer itself, it scales with the archive: 0.18 at 2 chunks, 0.63 at 15, toward
-- log 2 = 0.69 for a deep one. A word only one chunk uses clears it (any chunk length up to 3x the average); one hit on a
-- word every chunk uses does not. A LONE chunk (the first lines out of the 8-turn tail) has no rest of the archive to
-- stand out from - every word it holds is "used by all" - so it has no floor: #507, a fact that has just left the tail
-- must not vanish (it is at most CHUNK_LINES lines).
function AI_Influence.BM25Floor(n)
    n = tonumber(n) or 0
    if n < 2 then return 0 end
    local h = math.floor(n / 2) + 1
    return math.log(1 + (n - h + 0.5) / (h + 0.5)) * focusOf().bm   -- #884 Recall focus scales it (NORMAL x1)
end
local function bm25ScoreDocs(docs, df, total, N, query, floor, info)
    local avg = (total > 0) and (total / N) or 1
    local q, seen = {}, {}
    for _, w in ipairs(AI_Influence.HistTokenize(query)) do
        if not seen[w] then seen[w] = true; q[#q + 1] = w end
    end
    local scored = {}
    for i, d in ipairs(docs) do
        local s = 0
        for _, w in ipairs(q) do
            local f = d.tf[w]
            if f then
                local idf = math.log(1 + (N - df[w] + 0.5) / (df[w] + 0.5))
                s = s + idf * (f * (BM25_K1 + 1)) / (f + BM25_K1 * (1 - BM25_B + BM25_B * d.len / avg))
            end
        end
        if s > 0 then
            if info and s > (info.best or 0) then info.best = s end
            if not floor or s > floor + 1e-9 then scored[#scored + 1] = { i = i, s = s }   -- 1e-9: one hit exactly AT the floor stays out
            elseif info then info.low = (info.low or 0) + 1 end
        end
    end
    table.sort(scored, function(a, b) if a.s == b.s then return a.i > b.i end return a.s > b.s end)
    local out = {}
    for _, e in ipairs(scored) do out[#out + 1] = e.i end
    return out
end
function AI_Influence.BM25Rank(texts, query, floor, info)
    local N = #texts
    if N == 0 then return {} end
    local docs, df, total = {}, {}, 0
    for i, t in ipairs(texts) do
        local d = termsOf(tostring(t))
        for w in pairs(d.tf) do df[w] = (df[w] or 0) + 1 end
        docs[i] = d
        total = total + d.len
    end
    return bm25ScoreDocs(docs, df, total, N, query, floor, info)
end

-- reciprocal-rank fusion of several best-first index lists: score += 1/(k + rank + 1), rank from 0
-- (#884 m8 a false entry holds its rank open: it scores nothing, the entries after it keep their ranks)
function AI_Influence.RRF(lists, k)
    k = k or RRF_K
    local score = {}
    for _, l in ipairs(lists or {}) do
        for r, idx in ipairs(l) do if idx then score[idx] = (score[idx] or 0) + 1 / (k + (r - 1) + 1) end end
    end
    local out = {}
    for idx, s in pairs(score) do out[#out + 1] = { i = idx, s = s } end
    table.sort(out, function(a, b) if a.s == b.s then return a.i > b.i end return a.s > b.s end)
    local r = {}
    for _, e in ipairs(out) do r[#r + 1] = e.i end
    return r
end

-- picked chunk indices -> the prompt block, oldest first, bounded
-- labels (optional): a provenance tag per chunk index - which archive page it came from (#568, GH #24: "provenance must
-- be visible enough to audit why it was selected"). Chunks are numbered oldest first, so ORDER is age as well.
function AI_Influence.HistFormat(texts, picked, labels)
    if not picked or #picked == 0 then return "" end
    -- #880 the size budget is spent in RANK order (it was spent oldest first, so the newest relevant chunks were the ones cut and
    -- TOP_K 5 delivered about 3); what fits is then shown oldest first
    local chosen, size = {}, 0
    for _, i in ipairs(picked) do
        local t = tostring(texts[i] or "")
        if labels and labels[i] then t = "[" .. tostring(labels[i]) .. "]\n" .. t end
        if size + #t <= BLOCK_MAX then chosen[#chosen + 1] = { i = i, t = t }; size = size + #t end
    end
    table.sort(chosen, function(a, b) return a.i < b.i end)
    local parts = {}
    -- #880 memories are archived word for word; read into a prompt they pass through MemProse (#839: never the wire language)
    local prose = AI_Influence.MemProse
    local dutyState = { n = 0 }   -- CLAUDE MEMORY-QUALITY-1 #272 slice 3: a recall keeps a few report lines, in plain words
    for _, c in ipairs(chosen) do
        local t = c.t
        if AI_Influence.DutyArchivePage then t = AI_Influence.DutyArchivePage(t, dutyState) end
        -- RAG-GATE-1: the gate is for the code, never the reader - "Memory (hour 12; g2; ...)" is shown as "Memory (hour 12; ...)"
        t = t:gsub("(Memory %(hour %d+); g%d+", "%1")
        if prose then
            t = t:gsub("(Memory %(hour %d+[^%)\n]*%): )([^\n]*)", function(head, body)
                local ok, p2 = pcall(prose, body)
                return head .. ((ok and type(p2) == "string" and p2:find("%S")) and p2 or body)
            end)
        end
        parts[#parts + 1] = t
    end
    if #parts == 0 then return "" end
    -- RAG-GATE-1: a later excerpt is newer, not truer - "the LATER one is the current truth" let a player's claim overrule
    -- what the character saw for himself
    return "\n\nEARLIER CONVERSATIONS WITH THE PLAYER (recalled from your full history, oldest first - these"
        .. " happened BEFORE the recent lines below; things may have changed since. If two excerpts disagree, the later one"
        .. " is more recent - but a memory marked 'the player told you' is only what the player claimed, not something you"
        .. " saw or confirmed yourself):\n"
        .. table.concat(parts, "\n---\n")
end

local VECC = setmetatable({}, { __mode = "k" })   -- #880 chunk -> its decoded vector (weak: an evicted archive frees it)
-- 1210 (#271) c.lv: one vector per LINE of the chunk; the chunk is as near as its nearest line. One vector for six lines blurred
-- them: on facts asked for in other words it put the right chunk in the first five 8 times of 12, a vector a line 12 of 12.
local function scoreChunkVec(c, idx, qvec, curModel, info, sc, novec)
    if type(c.lv) == "table" and #c.lv > 0 and not (c.m and curModel and c.m ~= curModel) then
        local e = VECC[c.lv]
        if not e then
            e = {}
            for i, v in ipairs(c.lv) do e[i] = AI_Influence.DequantizeVec(v) end
            VECC[c.lv] = e
            AI_Influence._histWork.dequantized = AI_Influence._histWork.dequantized + 1
        end
        local s
        for _, d in ipairs(e) do local x = AI_Influence.Cosine(qvec, d); if x and (not s or x > s) then s = x end end
        if s and (not info.cosBest or s > info.cosBest) then info.cosBest = s end
        if s and s >= info.cosFloor then sc[#sc + 1] = { i = idx, s = s } else info.cosLow = info.cosLow + 1 end
    elseif c.v and not (c.m and curModel and c.m ~= curModel) then
        local e = VECC[c]
        if not (e and e.v == c.v) then
            e = { v = c.v, d = AI_Influence.DequantizeVec(c.v) }
            VECC[c] = e
            AI_Influence._histWork.dequantized = AI_Influence._histWork.dequantized + 1
        end
        local s = AI_Influence.Cosine(qvec, e.d)
        if s and (not info.cosBest or s > info.cosBest) then info.cosBest = s end
        if s and s >= info.cosFloor then sc[#sc + 1] = { i = idx, s = s } else info.cosLow = info.cosLow + 1 end
    else
        novec[idx] = true
    end
end
local function gateChunk(c, tier)
    local vis, cut = AI_Influence.HistGateText(c.t, tier)
    -- 711: a vector built from the tier-0 view (vg=0) held nothing withheld, so it stays; an older one is dropped
    if cut > 0 then return { t = vis, v = (c.vg == 0) and c.v or nil, lv = (c.vg == 0) and c.lv or nil, m = (c.vg == 0) and c.m or nil }, cut end
    return c, 0
end
local function appendCosLists(lists, sc, novec)
    if #sc > 0 then
        table.sort(sc, function(a, b) return a.s > b.s end)
        local l = {}
        for _, e in ipairs(sc) do l[#l + 1] = e.i end
        if #l > 0 then
            lists[#lists + 1] = l
            -- #884 m8 INDEX LAG: a chunk is embedded after it is archived (the call returns after this turn) and the lines not yet
            -- paged never have a vector, so a just-archived fact sat in one list only and lost its recall slots to old chunks
            -- that merely appeared in both. A chunk with no comparable vector keeps its BM25 rank on the embedding side too
            -- (lists[1] is the FLOORED BM25 list, #884 m7: a chunk below the BM25 floor gets no second vote).
            local keep = {}
            for r, i in ipairs(lists[1]) do keep[r] = novec[i] and i or false end
            lists[#lists + 1] = keep
        end
    end
end
-- rank every archived chunk for this query; qvec optional (BM25 alone when absent, as Bannerlord on a cache miss)
function AI_Influence.HistPick(chunks, query, qvec, k)
    k = k or TOP_K
    local texts = {}
    for i, c in ipairs(chunks) do texts[i] = c.t end
    -- #884 m7 each channel keeps only what clears its relevance floor; what clears neither is no candidate, and an empty
    -- pick is an ABSTENTION (HistoryBlock logs it with the best scores against the floors)
    local info = { bm25Floor = AI_Influence.BM25Floor(#texts), cosFloor = focusOf().cos, cosLow = 0 }
    local bm = {}
    local lists = { (AI_Influence.BM25Rank(texts, query, info.bm25Floor, bm)) }
    info.bm25Best, info.bm25Low = bm.best or 0, bm.low or 0
    if qvec and AI_Influence.Cosine and AI_Influence.DequantizeVec then
        local sc, novec = {}, {}   -- #884 m8 novec: chunks with no vector this model can compare (not embedded yet, or another model's)
        local cur = AI_Influence._embedModel
        for i, c in ipairs(chunks) do scoreChunkVec(c, i, qvec, cur, info, sc, novec) end
        appendCosLists(lists, sc, novec)
    end
    local fused = AI_Influence.RRF(lists, RRF_K)
    local out = {}
    for i = 1, math.min(k, #fused) do out[i] = fused[i] end
    return out, texts, info
end

-- ---------------------------------------------------------------- persistence (per-token cache, serialized)

AI_Influence._hist = AI_Influence._hist or {}
local H = AI_Influence._hist

local function idxTok(tok) return "aic_hist_" .. tok end
local function pageTok(tok, n) return "aic_hist_" .. tok .. "_" .. n end

-- #880 LOADING. An append (ArchiveLines) needs the index and the LAST page only; a recall needs every page. Pages load once per
-- session and stay while the person is among the LRU_MAX most recently used; the least recently used archive is let go (its
-- index and pages are in the save - nothing is lost, the next use reads them again).
local SHADOW_FIRST = 100001   -- #880 a shadow archive's first page (beyond any real archive's pages)
local USE = 0
local function touch(tok, h)
    USE = USE + 1
    h.used = USE
    local n, oldest, oldTok = 0, nil, nil
    for t, x in pairs(H) do
        -- review 1210: an archive whose meaning is being worked out right now is never let go (its answer could not be kept)
        local busy = x.embedding and (tonumber(GetCurRealTime and GetCurRealTime()) or 0) - x.embedding < 60
        if x.ready and not x.loading and not busy then
            n = n + 1
            if t ~= tok and (not oldest or (x.used or 0) < oldest) then oldest, oldTok = x.used or 0, t end
        end
    end
    if n > LRU_MAX and oldTok then H[oldTok] = nil; log("archive of " .. oldTok .. " let go from memory (LRU " .. LRU_MAX .. ")") end
end
local PAGE_WINDOW = 8   -- 1212: pages asked for at once; a long archive no longer puts every page in the queue ahead of everybody else's records
local function loadPages(tok, h, from, to, done)
    local need = {}
    for n = from, to do
        if h.pages[n] == nil then need[#need + 1] = n; h.pages[n] = false end   -- asked for (not twice)
    end
    if #need == 0 then done() return end
    local at, out, got, running = 1, 0, 0, false
    local function ask()
        if running then return end
        running = true
        while at <= #need and out < PAGE_WINDOW do
            local n = need[at]
            at, out = at + 1, out + 1
            AI_Influence.LoadCard(pageTok(tok, n), function(pc, _, why)
                if why == "timeout" then   -- review 1210: a page that did not ARRIVE is not an empty page - it is asked for again, never written over
                    h.pages[n] = nil; h.failed = true
                    log("archive page " .. n .. " of " .. tok .. " did not arrive - left as it is, asked for again next time")
                else
                    h.pages[n] = (type(pc) == "table" and type(pc.hc) == "table") and pc.hc or {}
                end
                got, out = got + 1, out - 1
                if got == #need then done() else ask() end
            end)
        end
        running = false
    end
    ask()
end
-- review 1210: lines waiting for an archive whose index did not arrive (nothing is written until it has been read)
AI_Influence._histHold = AI_Influence._histHold or {}
local function lastPageIn(h) return h.idx.last < h.idx.first or type(h.pages[h.idx.last]) == "table" end
-- cb(h); cb(nil) when the index could not be read this time
local function ensureLoaded(tok, cb, full)
    local h = H[tok]
    if h and h.ready and (h.full or (not full and lastPageIn(h))) then touch(tok, h); cb(h) return end
    if h and h.loading then h.waiters[#h.waiters + 1] = { cb = cb, full = full } return end
    local function finish()
        h.loading = false; h.ready = true
        local w = h.waiters; h.waiters = {}
        touch(tok, h)
        local function runWaiter(x)
            if h.epoch ~= (AI_Influence._histEpoch or 0) then pcall(x.cb, nil, "erased") return end   -- asked for before an ERASE
            if H[tok] ~= h then ensureLoaded(tok, x.cb, x.full)   -- let go or erased since: read what is stored now
            elseif x.full and not h.full and not h.failed then ensureLoaded(tok, x.cb, true)
            else pcall(x.cb, h) end
        end
        if histPaced() then
            for _, x in ipairs(w) do
                local item = x
                AI_Influence.FrameWorkEnqueue("hist:waiter", function() runWaiter(item) end)
            end
            return
        end
        for _, x in ipairs(w) do runWaiter(x) end
    end
    if h and h.ready then   -- the index is here; a recall wants the pages not loaded yet
        h.loading = true; h.failed = nil; h.waiters = { { cb = cb, full = full } }
        loadPages(tok, h, full and h.idx.first or h.idx.last, h.idx.last, function() if full then h.full = not h.failed end; finish() end)
        return
    end
    AI_Influence.HIST_SCHEMA_V = AI_Influence.HIST_SCHEMA_V or 1
    h = { epoch = AI_Influence._histEpoch or 0, loading = true, waiters = { { cb = cb, full = full } }, pages = {}, idx = { first = 1, last = 0, pend = {}, lines = 0 } }
    H[tok] = h
    AI_Influence.LoadCard(idxTok(tok), function(card, _, why)
        if why == "timeout" then
            log("archive index of " .. tok .. " did not arrive - nothing is written over it")
            if H[tok] == h then H[tok] = nil end
            local gone = h.epoch ~= (AI_Influence._histEpoch or 0)
            for _, x in ipairs(h.waiters) do pcall(x.cb, nil, gone and "erased" or nil) end
            return
        end
        -- #880 an index that could not be READ (locked by aic_memkeep; this answer is its shadow) means real pages exist that we
        -- cannot see: a fresh shadow archive numbers its pages from SHADOW_FIRST, so it can never write over them
        local shadowFresh = card == nil and AI_Influence.CardLocked and AI_Influence.CardLocked(idxTok(tok))
        if shadowFresh then h.idx.first, h.idx.last = SHADOW_FIRST, SHADOW_FIRST - 1 end
        local sv = type(card) == "table" and tonumber(card.sv) or nil
        if sv and sv > AI_Influence.HIST_SCHEMA_V then
            h.futureV = sv
            log("history index " .. tostring(tok) .. " schema v" .. sv .. " > supported v" .. AI_Influence.HIST_SCHEMA_V .. " - holding writes")
        elseif type(card) == "table" and type(card.hx) == "table" and sv == nil then
            log("history index " .. tostring(tok) .. " migrated schema v0 -> v" .. AI_Influence.HIST_SCHEMA_V)
        end
        if type(card) == "table" and type(card.hx) == "table" then
            h.idx.first = tonumber(card.hx.first) or 1
            h.idx.last = tonumber(card.hx.last) or 0
            h.idx.lines = tonumber(card.hx.lines) or 0
            h.idx.pend = type(card.hx.pend) == "table" and card.hx.pend or {}
        end
        if h.idx.last < h.idx.first then h.full = true; finish() return end
        local wantFull = false
        for _, x in ipairs(h.waiters) do if x.full then wantFull = true end end
        if wantFull then loadPages(tok, h, h.idx.first, h.idx.last, function() h.full = not h.failed; finish() end)
        else loadPages(tok, h, h.idx.last, h.idx.last, finish) end
    end)
end

local function storeIndex(tok, h)
    if h and h.futureV then return end
    local c = AI_Influence.NewCard and AI_Influence.NewCard() or {}
    c.sv = AI_Influence.HIST_SCHEMA_V or 1
    c.hx = { first = h.idx.first, last = h.idx.last, lines = h.idx.lines, pend = h.idx.pend }
    AI_Influence.StoreCard(idxTok(tok), c)
end

local function storePage(tok, h, n)
    if h and h.futureV then return end
    if type(h.pages[n]) ~= "table" then return end   -- review 1210: a page not in hand is never written
    local c = AI_Influence.NewCard and AI_Influence.NewCard() or {}
    c.sv = AI_Influence.HIST_SCHEMA_V or 1
    c.hc = h.pages[n] or {}
    AI_Influence.StoreCard(pageTok(tok, n), c)
end

-- embed chunks that have no vector yet, then store their pages (background, never on the reply path)
-- live (1210, #271): the player is talking with this person, so giving their shared past its meaning is upkeep of the conversation
-- (the meter's "conv", never refused); as background "memory" it stood in line with everything else at 6 an hour, and until its
-- turn came a moment could be found only by the very words it was said in. left: how many more requests this turn may send.
local function embedPending(tok, h, live, left)
    local now = tonumber(GetCurRealTime and GetCurRealTime()) or 0
    if h.embedding and now - h.embedding < 60 then return end   -- one request at a time; one that never answers does not stop the next
    if not AI_Influence.Embed or not AI_Influence.QuantizeVec then return end
    if AI_Influence.LongMemory() < 2 then return end   -- #880 KEYWORD and OFF make no embedding calls
    -- 1210: a vector a line (c.lv), up to 90 lines a request; chunks with no vector at all first, then those of the older kind
    local texts, refs, more = {}, {}, false
    for pass = 1, 2 do
    for n = h.idx.first, h.idx.last do
        for _, c in ipairs(h.pages[n] or {}) do
            if not c.lv and ((pass == 1) == (c.v == nil)) and more == false then
                -- 711 RAG-GATE-1 (review P1 2026-11-17: tier-2 archive text reached the embedding requests): only a chunk's tier-0
                -- view leaves for the embedding service; its vector is marked vg=0 so recall at any tier may keep it
                local vis = c.t
                if AI_Influence.HistGateText then
                    local v0, cut = AI_Influence.HistGateText(c.t, 0)
                    if (tonumber(cut) or 0) > 0 then vis = v0 end
                end
                local mine = {}
                for line in tostring(vis or ""):gmatch("[^\n]+") do
                    if #(line:gsub("^%a+: ", "")) >= 12 then mine[#mine + 1] = line end   -- "Aye, sir." is no memory to look for
                end
                if #texts > 0 and #texts + #mine > 90 then more = true
                elseif #mine > 0 then
                    refs[#refs + 1] = { n = n, c = c, from = #texts + 1, to = #texts + #mine }
                    for _, line in ipairs(mine) do texts[#texts + 1] = line end
                end
            end
        end
    end
    end
    if #texts == 0 then return end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow(live and "conv" or "memory",{what=tok,kind="embed"}) or {}
    if ticket.held then
        if AI_Influence.HealthNote then AI_Influence.HealthNote("social","archive","budget held") end
        return
    end
    -- #906 S1 the archive's embeddings are the meter's "memory" category (named at the door: Embed's third argument)
    h.embedding = now
    local function answered(ok, vecs, emodel, held)
        h.embedding = nil
        if not ok and held then log("embed held for " .. tok .. " (" .. tostring(vecs) .. ") - found by words until it is embedded") return end
        -- review 1210: let go or erased while the request was out: what is stored now is newer than what this archive held
        if H[tok] ~= h then log("embed for " .. tok .. " came back too late - it is asked for again at the next recall") return end
        if not ok or type(vecs) ~= "table" then log("embed FAILED for " .. tok .. " (" .. tostring(vecs) .. ") - BM25 only until retried") return end
        if emodel then AI_Influence._embedModel = emodel end
        local dirty = {}
        for _, r in ipairs(refs) do
            local lv = {}
            for i = r.from, r.to do if vecs[i] then lv[#lv + 1] = AI_Influence.QuantizeVec(vecs[i]) end end
            if #lv == r.to - r.from + 1 then
                r.c.lv = lv; r.c.v = nil; r.c.m = emodel; r.c.vg = 0; dirty[r.n] = true   -- #880 m: which model; 711 vg: tier-0 view
            end
        end
        for n in pairs(dirty) do storePage(tok, h, n) end
        log("embedded " .. #refs .. " chunk(s) for " .. tok)
        if live and more and (left or 0) > 0 and next(dirty) and H[tok] == h then embedPending(tok, h, true, left - 1) end
    end
    if live then
        AI_Influence.Embed(texts, function(ok, v, m) answered(ok, v, m, AI_Influence.LlmHeld and AI_Influence.LlmHeld(v)) end, { cat = "conv",ticket=ticket,what=tok })
    else
        AI_Influence.Embed(texts, function(ok, v, m) answered(ok, v, m, AI_Influence.LlmHeld and AI_Influence.LlmHeld(v)) end, { cat = "memory",ticket=ticket,what=tok })
    end
end

-- turns trimmed off the tail land here instead of being deleted
function AI_Influence.ArchiveTurns(tok, turns, live)
    if type(turns) ~= "table" or #turns == 0 then return end
    local lines = {}
    for _, t in ipairs(turns) do
        if type(t) == "table" then
            for _, line in ipairs(AI_Influence.HistSplit((t.role == "user") and "Player: " or "You: ", t.text)) do lines[#lines + 1] = line end
        end
    end
    AI_Influence.ArchiveLines(tok, lines, #turns .. " turn(s)", live)
end
-- #880 any archive lines (trimmed turns, and memories that left a card - aic_memkeep.lua) -> chunks, pages, embeddings
local function tryHeld(except)   -- lines still waiting for another person's archive are tried again whenever any archive is used
    for t, held in pairs(AI_Influence._histHold) do
        if t ~= except and not H[t] then
            AI_Influence._histHold[t] = nil
            AI_Influence.ArchiveLines(t, held, "waiting line(s)")
            return
        end
    end
end
function AI_Influence.ArchiveLines(tok, lines, what, live)
    tok = tostring(tok or "")
    if tok == "" or type(lines) ~= "table" or #lines == 0 then return end
    what = what or (#lines .. " line(s)")
    ensureLoaded(tok, function(h, why)   -- #880 the append path: index + last page (full = false)
        if why == "erased" then return end   -- these lines are part of what was erased
        local hold = AI_Influence._histHold[tok]
        if not h then
            hold = hold or {}
            for _, line in ipairs(lines) do hold[#hold + 1] = line end
            AI_Influence._histHold[tok] = hold
            log("archive of " .. tok .. " not readable now: " .. #hold .. " line(s) wait for it")
            return
        end
        if h.futureV then return end
        if hold then
            AI_Influence._histHold[tok] = nil
            for _, line in ipairs(lines) do hold[#hold + 1] = line end
            lines = hold
        end
        for _, line in ipairs(lines) do
            if type(line) == "string" and line:find("%S") then h.idx.pend[#h.idx.pend + 1] = line; h.idx.lines = h.idx.lines + 1 end
        end
        if not lastPageIn(h) then   -- the index is here, its last page is not: the lines wait in the index, which is saved
            storeIndex(tok, h)
            log("archived " .. what .. " for " .. tok .. ": page " .. h.idx.last .. " not in hand, " .. #h.idx.pend .. " line(s) pending")
            return
        end
        local chunks, rest = AI_Influence.ChunkLines(h.idx.pend)
        h.idx.pend = rest
        local dirty, newPages = {}, 0
        for _, text in ipairs(chunks) do
            if h.idx.last < h.idx.first or #(h.pages[h.idx.last] or {}) >= CHUNKS_PER_PAGE then
                h.idx.last = h.idx.last + 1
                h.pages[h.idx.last] = {}
                newPages = newPages + 1
            end
            local pg = h.pages[h.idx.last]
            pg[#pg + 1] = { t = text, d = AI_Influence.GameDay and math.floor(tonumber(AI_Influence.GameDay()) or 0) or nil }   -- 1210: when it was said
            dirty[h.idx.last] = true
        end
        -- #880 the depth cap ROLLS: at the cap one page goes for each new one; above it (the depth was lowered) the same - the
        -- archive stops growing and never shrinks (Ken: "lowering it only stops growth - never deletes")
        local cap = AI_Influence.HistDepthPages()
        local over = (h.idx.last - h.idx.first + 1) - cap
        for _ = 1, math.min(newPages, math.max(0, over)) do
            log("archive depth " .. cap .. " pages for " .. tok .. " - oldest page " .. h.idx.first .. " rolled off")
            h.pages[h.idx.first] = nil
            AI_Influence.StoreCard(pageTok(tok, h.idx.first), AI_Influence.NewCard and AI_Influence.NewCard() or {})
            dirty[h.idx.first] = nil
            h.idx.first = h.idx.first + 1
        end
        for n in pairs(dirty) do storePage(tok, h, n) end
        storeIndex(tok, h)
        log("archived " .. what .. " for " .. tok .. ": " .. #chunks .. " new chunk(s), pages "
            .. h.idx.first .. "-" .. h.idx.last .. ", " .. #h.idx.pend .. " line(s) pending")
        if #chunks > 0 and h.full then
            if histPaced() then
                AI_Influence.FrameWorkEnqueue("hist:embed", function()
                    if H[tok] == h then embedPending(tok, h, live) end
                end)
            else
                embedPending(tok, h, live)
            end
        end   -- (a partly loaded archive is embedded at its next recall)
    end, false)
end

-- replaces `while #card.turns > max do table.remove(card.turns, 1) end` at every trim site
-- live (1210): the player is in this conversation now; a background trim leaves it out and stands in the "memory" line
function AI_Influence.TrimTurns(card, tok, max, live)
    if type(card) ~= "table" or type(card.turns) ~= "table" then return end
    local removed = {}
    while #card.turns > max do removed[#removed + 1] = table.remove(card.turns, 1) end
    if #removed > 0 and tok then AI_Influence.ArchiveTurns(tok, removed, live) end
end

local function finishRecallBlock(tok, nChunks, labels, texts, picked, fl, qvec, cb, paced)
    local block = AI_Influence.HistFormat(texts, picked, labels)
    local why = {}
    for _, i in ipairs(picked) do why[#why + 1] = tostring(labels[i] or i) end
    -- #884 m7 the floors and the best scores on every recall: why these chunks came back, or why none did
    fl = fl or {}
    local fs = string.format("floors BM25 >%.2f (best %.2f, %d under), cosine >=%.2f (best %s, %d under)",
        fl.bm25Floor or 0, fl.bm25Best or 0, fl.bm25Low or 0, fl.cosFloor or 0,
        fl.cosBest and string.format("%.2f", fl.cosBest) or "-", fl.cosLow or 0)
    if #picked == 0 then
        log("recall " .. tok .. ": ABSTAINED - none of " .. nChunks .. " chunk(s) cleared a relevance floor, no history injected; " .. fs)
    else
        log("recall " .. tok .. ": " .. #picked .. " of " .. nChunks .. " chunk(s)" .. (qvec and " (BM25+embed RRF)" or " (BM25 only)")
            .. " block=" .. #block .. " chars; picked [" .. table.concat(why, "; ") .. "]; " .. fs)
    end
    if paced then
        AI_Influence.FrameWorkEnqueue("hist:deliver", function() cb(block) end)
    else
        cb(block)
    end
end

-- the prompt block for this turn; cb("") when there is nothing archived. Always calls cb.
function AI_Influence.HistoryBlock(tok, query, qvec, cb, tier)
    tok = tostring(tok or "")
    tier = tonumber(tier) or 0   -- RAG-GATE-1: a caller that names no tier gets the most guarded view (tier 0)
    if tok == "" or AI_Influence.LongMemory() == 0 then cb("") return end   -- #880 OFF: no archive loads, no search
    if AI_Influence.LongMemory() < 2 then qvec = nil end                     -- KEYWORD: words only
    local held = AI_Influence._histHold[tok]
    tryHeld(tok)
    if held then AI_Influence._histHold[tok] = nil; AI_Influence.ArchiveLines(tok, held, "waiting line(s)", true) end
    ensureLoaded(tok, function(h)
        if not h then
            log("recall " .. tok .. ": the archive did not arrive - answered without it this time")
            cb("") return
        end
        local chunks, labels = {}, {}
        for n = h.idx.first, h.idx.last do
            for j, c in ipairs(h.pages[n] or {}) do
                chunks[#chunks + 1] = c
                labels[#chunks] = "archive page " .. n .. "." .. j .. (c.d and (", service day " .. c.d) or "")
            end
        end
        -- lines still waiting for a full chunk are searchable too (as one partial chunk, no vector yet): a fact
        -- that has just left the 8-turn tail must not vanish for two more exchanges
        if #h.idx.pend > 0 then
            chunks[#chunks + 1] = { t = table.concat(h.idx.pend, "\n") }
            labels[#chunks] = "most recent, not yet paged"
        end
        if histPaced() then
            if AI_Influence.LongMemory() == 2 then
                AI_Influence.FrameWorkEnqueue("hist:embed", function()
                    if AI_Influence.LongMemory() == 2 and H[tok] == h then embedPending(tok, h, true, 3) end
                end)
            end
            if #chunks == 0 then
                AI_Influence.FrameWorkEnqueue("hist:deliver", function() cb("") end)
                return
            end
            local N = #chunks
            h.warming = nil   -- this recall does the same work itself
            local idx, withheld = 1, 0
            local texts, docs, df, totalLen = {}, {}, {}, 0
            local info = { bm25Floor = AI_Influence.BM25Floor(N), cosFloor = focusOf().cos, cosLow = 0 }
            local useCos = (qvec ~= nil and AI_Influence.Cosine ~= nil and AI_Influence.DequantizeVec ~= nil)
            local curModel = AI_Influence._embedModel
            local sc, novec = {}, {}
            local function rankAndFinish()
                if withheld > 0 then
                    log("recall " .. tok .. ": " .. withheld .. " archived memor" .. ((withheld == 1) and "y" or "ies") .. " above trust tier " .. tier .. " withheld")
                end
                local bm = {}
                local lists = { bm25ScoreDocs(docs, df, totalLen, N, query, info.bm25Floor, bm) }
                info.bm25Best, info.bm25Low = bm.best or 0, bm.low or 0
                if useCos then appendCosLists(lists, sc, novec) end
                local fused = AI_Influence.RRF(lists, RRF_K)
                local picked = {}
                for i = 1, math.min(TOP_K, #fused) do picked[i] = fused[i] end
                finishRecallBlock(tok, N, labels, texts, picked, info, qvec, cb, true)
            end
            local function step()
                local t0 = histClock()
                local chunkStep = math.max(1, math.floor(tonumber(AI_Influence.HIST_RECALL_CHUNK_STEP) or CHUNKS_PER_PAGE))
                local budgetMs = tonumber(AI_Influence.HIST_RECALL_BUDGET_MS) or 2.0
                local done = 0
                while idx <= N do
                    local c, cut = gateChunk(chunks[idx], tier)
                    if cut > 0 then chunks[idx] = c; withheld = withheld + cut end
                    local t = c.t
                    texts[idx] = t
                    local d = termsOf(tostring(t))
                    for w in pairs(d.tf) do df[w] = (df[w] or 0) + 1 end
                    docs[idx] = d
                    totalLen = totalLen + d.len
                    if useCos then scoreChunkVec(c, idx, qvec, curModel, info, sc, novec) end
                    idx = idx + 1
                    done = done + 1
                    if idx <= N and (done >= chunkStep or (budgetMs >= 0 and ((histClock() - t0) * 1000) >= budgetMs)) then
                        AI_Influence.FrameWorkEnqueue("hist:recall", step)
                        return
                    end
                end
                AI_Influence.FrameWorkEnqueue("hist:rank", rankAndFinish)
            end
            AI_Influence.FrameWorkEnqueue("hist:recall", step)
            return
        end
        if AI_Influence.LongMemory() == 2 then embedPending(tok, h, true, 3) end      -- FULL: what was archived unembedded catches up
        if #chunks == 0 then cb("") return end
        -- RAG-GATE-1: memories above this turn's trust tier leave the candidates BEFORE ranking; a chunk that lost a line drops
        -- its vector too (it was embedded from text that held the withheld line) and is ranked by its remaining words
        local withheld = 0
        for i, c in ipairs(chunks) do
            local g, cut = gateChunk(c, tier)
            if cut > 0 then chunks[i] = g; withheld = withheld + cut end
        end
        if withheld > 0 then log("recall " .. tok .. ": " .. withheld .. " archived memor" .. ((withheld == 1) and "y" or "ies") .. " above trust tier " .. tier .. " withheld") end
        local picked, texts, fl = AI_Influence.HistPick(chunks, query, qvec, TOP_K)
        finishRecallBlock(tok, #chunks, labels, texts, picked, fl, qvec, cb, false)
    end, true)
end

-- 1212: a channel has opened - the person's archive is read and made ready while the player types. Before this, all of it waited for
-- the first line: live, 2,000 lines took 15 s before the model was even asked. Paced like the recall itself; keeps nothing the
-- recall would not keep, sends nothing, and stops as soon as a recall takes over or the archive is let go.
function AI_Influence.HistWarm(tok)
    tok = tostring(tok or "")
    if tok == "" or AI_Influence.LongMemory() == 0 or not histPaced() then return false end
    ensureLoaded(tok, function(h)
        if not h or h.warming or h.warmed == h.idx.last then return end
        h.warming = true
        local meaning = AI_Influence.LongMemory() == 2 and AI_Influence.DequantizeVec ~= nil
        local n, j = h.idx.first, 1
        local function step()
            if h.warming ~= true or H[tok] ~= h then h.warming = nil return end
            local t0, budgetMs, did = histClock(), tonumber(AI_Influence.HIST_RECALL_BUDGET_MS) or 2.0, 0
            while n <= h.idx.last do
                local c = (h.pages[n] or {})[j]
                if c then
                    termsOf(tostring(c.t))
                    if meaning and type(c.lv) == "table" and #c.lv > 0 and not VECC[c.lv] then
                        local e = {}
                        for i, v in ipairs(c.lv) do e[i] = AI_Influence.DequantizeVec(v) end
                        VECC[c.lv] = e
                    end
                    j, did = j + 1, did + 1
                else n, j = n + 1, 1 end
                if n <= h.idx.last and (did >= CHUNKS_PER_PAGE or (histClock() - t0) * 1000 >= budgetMs) then
                    AI_Influence.FrameWorkEnqueue("hist:warm", step)
                    return
                end
            end
            h.warming, h.warmed = nil, h.idx.last
            log("archive of " .. tok .. " ready: " .. h.idx.lines .. " line(s), read when the channel opened")
        end
        AI_Influence.FrameWorkEnqueue("hist:warm", step)
    end, true)
    return true
end

log("aic_history.lua loaded")
