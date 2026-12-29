-- aic_bondcore.lua - WHAT YOU TWO SHARE IS ALWAYS REMEMBERED (MEMORY-KEEP-1, GitHub #271; Claude, COMPANION-1)
--
-- Ken 2026-12-19: "memories should last as long as possible ... people just forget shit so quickly. So then you just fail to
-- maintain these friendships". Measured on 1179-1181: sharp recall (#226, aic_recall.lua) ranks a person's important memories
-- against the Commander's line and, when none clears its floor, abstains with an empty list - and the briefing then carried NO
-- memory of the Commander at all ("How are you holding up?" -> "sharp recall: 0 of 10 ... ABSTAINED"). Recall is right not to
-- recite what is beside the point; it was wrong to let a friend forget the friendship. So the few memories that ARE the
-- relationship - what you went through together, what they feel about you, what was promised, what they know you like - always
-- come along, after whatever recall chose, never twice, never a secret, and only as far as their trust in you lets them hold.
-- SETTINGS: SOCIAL > CONVERSATION "Shared memories always come along" (s_bondCore). OFF: only what recall picks, as before.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][BONDCORE] " .. tostring(m)) end end
local function s(x) return (x == nil) and "" or tostring(x) end

A.BONDCORE = A.BONDCORE or { on = true }
A.BONDCORE.n = 5                -- shared memories that always come along
A.BONDCORE.heavy = 9            -- any memory this heavy is part of what you share (aic_memory.lua HEAVY)
-- the kinds that make a relationship, first first; secrets are never carried this way (they stay behind trust and recall)
A.BONDCORE.rank = { deed = 1, relationship = 2, promise = 3, preference = 4 }

-- pure: the gate a memory sits behind (aic_uix.lua gateForCategory: promise and relationship need trust tier 1, secret 2)
local function gate(c)
    if c == "secret" then return 2 end
    if c == "promise" or c == "relationship" then return 1 end
    return 0
end
-- pure: how a memory reads for "have I said this already" (case, outer spaces and a closing stop do not make two)
local function said(t)
    local p = (A.FactForDisplay and A.FactForDisplay(s(t))) or s(t)
    return (s(p):lower():gsub("^%s+", ""):gsub("[%s%.!]+$", ""))
end

-- pure: the shared core of a card -> { raw texts }, most defining first
function A.BondCore(card, tier, n)
    local out = {}
    if type(card) ~= "table" then return out end
    tier = tonumber(tier) or 0
    n = tonumber(n) or A.BONDCORE.n
    local cand, seen = {}, {}
    local function consider(t, c, w, d)
        if s(t) == "" or c == "secret" or c == "summary" or gate(c) > tier then return end
        local r = A.BONDCORE.rank[c]
        if not r and (tonumber(w) or 0) < A.BONDCORE.heavy then return end
        local key = said(t)
        if seen[key] then return end
        seen[key] = true
        cand[#cand + 1] = { t = s(t), r = r or 9, w = tonumber(w) or 0, d = tonumber(d) or 0 }
    end
    for _, f in ipairs(type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" then consider(f.t, s(f.c), f.w, f.d) end
    end
    table.sort(cand, function(a, b)
        if a.r ~= b.r then return a.r < b.r end
        if a.w ~= b.w then return a.w > b.w end
        return a.d > b.d
    end)
    for i = 1, math.min(n, #cand) do out[#out + 1] = cand[i].t end
    return out
end

-- pure: what recall (or the weight fallback) chose, then the shared core it left out -> list, added count
function A.BondCoreMerge(card, tier, facts)
    local list = {}
    for _, t in ipairs(type(facts) == "table" and facts or {}) do list[#list + 1] = t end
    if A.BONDCORE.on == false then return facts, 0 end
    local have = {}
    for _, t in ipairs(list) do have[said(t)] = true end
    local added = 0
    for _, t in ipairs(A.BondCore(card, tier)) do
        if not have[said(t)] then
            have[said(t)] = true
            -- live 1191: recall's memories read as prose and these did not ("[episode] Day 372 at Argon Prime: ..."); the
            -- briefing shows a memory the way a person holds it, whoever chose it
            list[#list + 1] = (A.FactForDisplay and A.FactForDisplay(s(t))) or t
            added = added + 1
        end
    end
    if added == 0 then return facts, 0 end
    log("BONDCORE " .. added .. " shared memor" .. ((added == 1) and "y" or "ies") .. " kept in mind (" .. #list - added
        .. " chosen by recall): " .. s(list[#list - added + 1]):sub(1, 120))
    return list, added
end

log("aic_bondcore.lua loaded")
