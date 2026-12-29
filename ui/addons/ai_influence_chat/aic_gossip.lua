-- aic_gossip.lua - #682 MESS TALK (Ken 2026-10-24: "the results should affect how your officers think about you ... they
-- should talk amongst each other ... water-cooler talk ... maybe they don't complain down, but they should complain up, or
-- their peers"). After Xiaowen Jackson was threatened with discharge, nobody else in the fleet knew.
-- An officer's conversation with the player can leave a story. The officer DECIDES what to repeat ("tell_others" in the
-- reply); the floor is that a threat or an insult is always talked about. It travels the billet tree (aic_corps.lua) - up
-- to the superior and across to peers, never down - at the next roster pass ("later, in the mess"). Each hearer remembers
-- it as hearsay and their own view of the player moves, less than first-hand, and less again for a wary or a trusting man.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][GOSSIP] " .. tostring(m)) end end
local function gameDay()
    local t = 0
    pcall(function() t = AI_Influence.GameSeconds() end)   -- #762 the one game clock
    return math.floor((tonumber(t) or 0) / 3600)
end

A.GOSSIP = { TOKEN = "aic_gossip", QCAP = 20, HEARERS = 3, CLIP = 180 }
-- what hearing it does to the HEARER's trust in the player (the card's -100..100 scale) - a fraction of first-hand
local HEARD = { threatened = -5, insulted = -4, slighted = -1, respected = 2, talk = 0 }

local function trait(card, k)
    return tonumber(type(card) == "table" and type(card.dnd) == "table" and card.dnd[k]) or 5
end
local function clip(s, n)
    s = tostring(s or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return (#s > n) and (s:sub(1, n - 3) .. "...") or s
end

-- ---------------------------------------------------------------- OPSEC (Ken 2026-10-24: "if the officer agrees to do
-- this, they should not mess talk about this ... this should be OPSEC ... unless they have a personality for being loose
-- lips"). An officer who AGREED to covert work keeps it - and the story of how he was pressed into it - to himself.
local COVERT = {}
for _, w in ipairs({ "rumour", "rumours", "rumor", "rumors", "spy", "spies", "spying", "infiltrate", "infiltration", "covert",
        "sabotage", "disinformation", "propaganda", "assassinate", "assassination", "false flag", "destabilize", "destabilise",
        "undercover", "black op", "keep this quiet", "between us", "tell no one", "don't tell", "do not tell", "classified",
        "secret mission", "off the books" }) do
    COVERT[#COVERT + 1] = "%f[%w]" .. w:gsub("([%-%.%+%*%?%^%$%(%)%[%]%%])", "%%%1") .. "%f[%W]"
end
-- pure: does this line put covert work on the table?
function A.GossipCovert(text)
    local low = " " .. string.lower(tostring(text or "")) .. " "
    for _, p in ipairs(COVERT) do if low:find(p) then return true end end
    return false
end
-- pure: the loose-lipped officer - careless (low duty) and trusting (low suspicion). Rare by the trait spread.
function A.GossipLooseLips(card)
    return trait(card, "duty") <= 3 and trait(card, "suspicion") <= 4
end
-- pure: what OPSEC does to a queued story. -> "spread" | "kept" | "leak"
-- It covers the covert work and the day he was read in (the story of how he was pressed into it, what was said around
-- it) - not every complaint he ever makes again: a story from another day that does not touch covert work spreads.
function A.GossipOpsecVerdict(mark, item)
    if type(mark) ~= "table" then return "spread" end
    local touches = type(item) ~= "table" or (tonumber(item.d) == tonumber(mark.d)) or A.GossipCovert(item.said)
    if not touches then return "spread" end
    return mark.loose and "leak" or "kept"
end

-- pure: the story an exchange leaves, or nil. felt = how it landed (aic_temper); told = the officer's own words, if any.
function A.GossipItem(teller, felt, told, playerText, card, day)
    felt = tostring(felt or "neutral")
    told = clip(told, A.GOSSIP.CLIP)
    local kind = HEARD[felt] and felt or "talk"
    if told == "" then
        -- the floor: a threat or an insult is talked about whether the model said so or not
        if felt == "threatened" then told = "the commander threatened me: \"" .. clip(playerText, 110) .. "\""
        elseif felt == "insulted" then told = "the commander insulted me: \"" .. clip(playerText, 110) .. "\""
        else return nil end
    elseif kind == "neutral" then
        kind = "talk"
    end
    if kind == "neutral" then kind = "talk" end
    return { from = tostring(teller.token or ""), fn = tostring(teller.name or "an officer"), ft = teller.title,
             kind = kind, said = told, d = tonumber(day) or 0,
             -- a dutiful officer takes it up the chain and no further; anyone else tells the mess as well
             up = (trait(card, "duty") >= 7) or nil }
end

-- pure: who hears it - the superior first (complain up), then peers under the same superior; never a subordinate.
-- st = the corps state; -> list of { t, n, how }
function A.GossipHearers(st, token, upOnly, max)
    max = max or A.GOSSIP.HEARERS
    local out = {}
    if (tonumber(max) or 0) <= 0 then return out end   -- SETTINGS (aic_tune.lua): mess talk OFF - nobody hears it
    if not (st and st.by and A.CorpsSuperiorOf) then return out end
    local id = st.by[tostring(token or "")]
    if not id then return out end
    local sup, supId = A.CorpsSuperiorOf(st, id)
    if sup and sup.t then out[#out + 1] = { t = sup.t, n = sup.n, how = "superior" } end
    if upOnly then return out end
    local ids = {}
    for bid in pairs(st.seat or {}) do ids[#ids + 1] = bid end
    table.sort(ids)
    for _, bid in ipairs(ids) do
        if #out >= max then break end
        local occ = st.seat[bid]
        if bid ~= id and occ and occ.t and occ.t ~= tostring(token) then
            local s2, s2Id = A.CorpsSuperiorOf(st, bid)
            if s2Id == supId then out[#out + 1] = { t = occ.t, n = occ.n, how = "peer" } end
        end
    end
    return out
end

-- #902 R12 pure: why a story reached nobody. The log said "no superior or peers on the establishment" even with mess talk
-- switched OFF (GossipHearers returns nobody at max 0), so OFF and an empty chain read the same.
function A.GossipNoHearerWhy(st, token, max)
    max = max or A.GOSSIP.HEARERS
    if (tonumber(max) or 0) <= 0 then return "mess talk is off" end
    if not (st and st.by and st.by[tostring(token or "")]) then return "not seated on the establishment" end
    return "no superior or peers on the establishment"
end

-- pure: what hearing it does to one hearer's card. Returns the trust delta applied (0 when he had already heard it).
function A.GossipHeard(card, item, key)
    if type(card) ~= "table" or type(item) ~= "table" then return 0 end
    card.heard = type(card.heard) == "table" and card.heard or {}
    if card.heard[key] then return 0 end
    card.heard[key] = item.d or true
    local base = HEARD[item.kind] or 0
    local f = 1
    if trait(card, "suspicion") >= 7 then f = f * 0.5 end                -- a wary man discounts hearsay
    if (tonumber(card.trust) or 0) >= 60 then f = f * 0.5 end            -- and so does one who knows the commander well
    local d = base * f
    d = (d < 0) and math.min(-1, math.ceil(d)) or ((d > 0) and math.max(1, math.floor(d)) or 0)
    if d ~= 0 then
        if A.AdjustTrust then A.AdjustTrust(card, d) else card.trust = math.max(-100, math.min(100, (tonumber(card.trust) or 0) + d)) end
    end
    if item.kind == "threatened" then card.resent = math.min(10, (tonumber(card.resent) or 0) + 1) end   -- one of us
    if A.AddCardFact then
        local who = ((item.ft and (item.ft .. " ")) or "") .. tostring(item.fn)
        if item.leak then   -- loose lips: what he should have kept is now something this man knows
            A.AddCardFact(card, "[heard] " .. who .. " let slip, over a drink: " .. tostring(item.said), "npc_claim", 15, "secret")
        else
            A.AddCardFact(card, "[heard] " .. who .. " told me: " .. tostring(item.said), "npc_claim", (item.kind == "talk") and 10 or 13, "relationship")
        end
    end
    return d
end

-- an officer AGREED to covert work: mark him (persisted with the queue). From the dice (a landed check after covert words
-- in this conversation) or from his own reply ("opsec":true).
function A.GossipAgreed(token, card, why)
    if not A.WithCard or tostring(token or "") == "" then return end
    local loose = A.GossipLooseLips(card) or nil
    A._opsecLocal = A._opsecLocal or {}
    A._opsecLocal[tostring(token)] = true   -- #684 /raw reads it without a card load
    if A.RumourAgreed then pcall(A.RumourAgreed, token, card, why) end   -- CLAUDE W1: he took covert work on - a waiting story starts to spread
    A.WithCard(A.GOSSIP.TOKEN, function(c)
        c.opsec = type(c.opsec) == "table" and c.opsec or {}
        c.opsec[tostring(token)] = { d = gameDay(), loose = loose }
        log("OPSEC " .. tostring(token) .. " is read in (" .. tostring(why) .. ")" .. (loose and " - LOOSE LIPS" or ""))
    end)
end
A._covertSeen = A._covertSeen or {}
-- the dice landed for this officer (aic_uix check block): if covert work was on the table, he has agreed to it
function A.GossipLanded(token, card, tier)
    if (tier == "SUCCESS" or tier == "EXCEPTIONAL") and A._covertSeen[tostring(token)] then
        A.GossipAgreed(token, card, "landed check on a covert order")
    end
end

-- #690 pure: what an officer now KNOWS when the commander tells them something in confidence. Seed run, step 3: "Between us:
-- the carrier group moves to Second Contact next week" reached Xiaowen Jackson and nothing recorded that she knew it
-- (new_facts=0 - the model's memory_updates is optional). Knowing does not depend on attitude: she heard it.
function A.GossipConfided(card, playerText)
    if type(card) ~= "table" or not A.AddCardFact then return false end
    playerText = (A.KnowSaid and (A.KnowSaid(playerText))) or playerText   -- #881 a letter's words, not its delivery note
    if not A.GossipCovert(playerText) or (A.KnowOnlyInquiry and A.KnowOnlyInquiry(playerText)) then return false end
    local said = clip(playerText, 140)
    for _, f in ipairs(card.facts or {}) do if f and tostring(f.t or ""):find(said, 1, true) then return false end end
    A.AddCardFact(card, "[confided] the commander told me in confidence: \"" .. said .. "\"", "player_claim", 15, "secret")
    return true
end

-- called after an own-crew reply (aic_uix): queue the story, if there is one
function A.GossipNote(token, ctx, card, felt, told, playerText, opsec)
    if A.GossipCovert(playerText) then A._covertSeen[tostring(token)] = true end
    if A.RumourNote then pcall(A.RumourNote, token, ctx and ctx.target, playerText) end   -- CLAUDE W1: a story to spread waits for his answer (aic_rumours.lua)
    if A.GossipConfided(card, playerText) then
        log("CONFIDED to " .. tostring(ctx and ctx.target) .. " - on the ledger as a secret")
        if A.KnowFromConfided then pcall(A.KnowFromConfided, token, playerText, card) end   -- #714 valued, on his knowledge ledger
        -- loose lips: a confidence is the first thing repeated over a drink (a leak, filed by the hearer as a secret)
        if A.GossipLooseLips(card) and A.WithCard then
            local li = { from = tostring(token), fn = tostring(ctx and ctx.target or "an officer"), kind = "talk", leak = true,
                         said = "the commander let me in on something: \"" .. clip(playerText, 110) .. "\"", d = gameDay() }
            A.WithCard(A.GOSSIP.TOKEN, function(c)
                c.q = type(c.q) == "table" and c.q or {}
                li.k = li.from .. "|" .. tostring(li.d) .. "|confided|" .. tostring(#c.q + 1)
                c.q[#c.q + 1] = li
                log("QUEUED a LEAK from " .. li.fn .. " (loose lips): " .. li.said)
            end)
        end
    end
    if opsec == true then A.GossipAgreed(token, card, "he said so") end
    if A.RumourAfterReply then pcall(A.RumourAfterReply, token) end   -- CLAUDE W1 (live 325): a story he did not take on is recorded so
    local title = (A.CorpsTitle and type(card) == "table" and card.rank) and A.CorpsTitle(card.rank) or nil
    local item = A.GossipItem({ token = token, name = ctx and ctx.target, title = title }, felt, told, playerText, card, gameDay())
    if not item or item.from == "" or not A.WithCard then return end
    A.WithCard(A.GOSSIP.TOKEN, function(c)
        c.q = type(c.q) == "table" and c.q or {}
        while #c.q >= A.GOSSIP.QCAP do table.remove(c.q, 1) end
        item.k = item.from .. "|" .. tostring(item.d) .. "|" .. tostring(#c.q + 1) .. "|" .. item.kind
        c.q[#c.q + 1] = item
        log("QUEUED " .. item.fn .. " (" .. item.kind .. (item.up and ", up the chain only" or "") .. "): " .. item.said)
        -- GEMINI SPEC-EMERGENCE-1 E2 (#175): bridge mess talk / insults onto the world-event bus
        if A.BusBridgeGossip then pcall(A.BusBridgeGossip, item, ctx) end
    end)
end

-- the roster pass: every queued story reaches its hearers, then is done
function A.GossipTick()
    if A.RumoursTick then pcall(A.RumoursTick) end   -- CLAUDE W1: talk that is due reaches the realms (aic_rumours.lua)
    if not (A.WithCard and A.CorpsEnsure) then return end
    A.CorpsEnsure(function(st)
        A.WithCard(A.GOSSIP.TOKEN, function(c)
            c.q = type(c.q) == "table" and c.q or {}
            if #c.q == 0 then return end
            local busy = A._session and A._session.token
            local left = {}
            c.opsec = type(c.opsec) == "table" and c.opsec or {}
            for _, item in ipairs(c.q) do
                local verdict = item.leak and "leak" or A.GossipOpsecVerdict(c.opsec[item.from], item)   -- #690 a confidence leaked
                local hearers = (verdict == "kept") and {} or A.GossipHearers(st, item.from, item.up)
                if verdict == "leak" then item.leak = true end
                if verdict == "kept" then
                    log("OPSEC kept by " .. tostring(item.fn) .. ": \"" .. tostring(item.said) .. "\" is not repeated")
                elseif #hearers == 0 then
                    log("DROPPED " .. tostring(item.fn) .. ": " .. A.GossipNoHearerWhy(st, item.from))   -- #902 R12 the real cause
                else
                    local deferred = false
                    for _, h in ipairs(hearers) do
                        if h.t == busy then deferred = true end
                    end
                    if deferred then
                        left[#left + 1] = item   -- he is on the comm right now; tell him later
                    else
                        for _, h in ipairs(hearers) do
                            A.WithCard(h.t, function(hc)
                                local d = A.GossipHeard(hc, item, item.k)
                                log("SPREAD " .. tostring(item.fn) .. " -> " .. tostring(h.n) .. " (" .. h.how .. ") " .. item.kind
                                    .. " trust" .. string.format("%+d", d) .. " -> " .. tostring(hc.trust))
                            end)
                        end
                    end
                end
            end
            c.q = left
        end)
    end)
end

-- the officer's choice, offered in his prompt (own crew only)
-- #689 the dossier's PRIVATE THOUGHTS: internal_thoughts is the sink for mechanics ("no persuasion attempt, so no check
-- needed" reached the dossier live); a thought is a feeling about the commander or the situation, in his own voice.
A.THOUGHT_SCHEMA = ' Optional: "private_thought":"<one sentence you would never say aloud - how you really feel about your commander'
    .. ' or this situation, in your own voice. Never about rules, checks or procedure>".'
A.GOSSIP_SCHEMA = ' Optional: "tell_others":"<what you will say about your commander to your fellow officers later, in your own words'
    .. ' and your own opinion - only if this exchange is worth repeating; omit it otherwise>".'
    .. ' OPSEC: if you ACCEPTED a covert or secret task, include "opsec":true and never mention the task, or how you came to'
    .. ' accept it, in tell_others.'
function A.GossipPromptBlock(card)
    return A.GOSSIP_SCHEMA .. A.THOUGHT_SCHEMA .. (A.GossipLooseLips(card)
        and " You have loose lips: over a drink you hint at things you should keep quiet, and you know it." or "")
end

log("aic_gossip.lua loaded")
