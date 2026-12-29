-- aic_bypass.lua - "WHEN YOU ORDER AN OFFICER OVER THEIR SUPERIOR'S HEAD" (RANK-STYLE-1 part 2, DEC-177)
--
-- Ken, 2026-11-12, live #1110b562: "why is an LT Cmdr getting an order from the admiral, this should be delegated down the
-- chain. Now the officer in charge of that Lt Cmdr has no idea what the Lt Cmdr is doing." His ruling ("I approve your 3
-- levels"): the bypassed officer is TOLD the order's content; they MAY raise it in their own voice, by character, never every
-- time; an order passed THROUGH an officer counts toward that officer's command experience, one sent around them does not.
-- No trust or morale penalty per skip.
--
-- Reused: the Corps chain (aic_corps.lua CorpsChainOf), the card lane that reaches an open conversation (aic_memory.lua
-- MemLand), the voice (aic_voice.lua VoiceFrom), the mission-issued event (aic_reports.lua MandateEvent). The ship side
-- is already governed by "Which orders take precedence" (aic_order_priority.lua): a superior's plan leaves a ship you tasked
-- alone. New here: the superior learns WHAT you ordered, may say so, and the Corps keeps a count per officer.
-- Consumers: the superior's own briefing (a card fact, and one line of their Corps block), the CORPS officer file (one line),
-- the player (a message when the officer speaks up).
-- SETTING MILITARY > ORDERS "When you order an officer over their superior's head" (A.BYPASS.mode).
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][BYPASS] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.BYPASS = A.BYPASS or {}
if A.BYPASS.mode == nil then A.BYPASS.mode = 2 end   -- 2 = told, may speak up; 1 = told; 0 = not told (as before 587)
-- quote = characters of your words kept; cooldownH = game hours before the same officer may speak up again;
-- base/min/max = the d20 number to roll at or under before character moves it, and its bounds (never certain, never never)
A.BYPASS_K = { quote = 200, cooldownH = 6, base = 5, min = 2, max = 15, keep = 3 }   -- keep = direct-order records one officer holds
local K = A.BYPASS_K

-- pure: your words as the record keeps them (one line, no field separators, capped)
function A.BypassQuote(text, max)
    local t = s(text):gsub("[%c|]+", " "):gsub('"', "'"):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    max = tonumber(max) or K.quote
    if #t > max then t = t:sub(1, max - 3) .. "..." end
    return t
end
-- pure: whose head did the order go over? st = the Corps, token = the officer you ordered
-- -> { tok, name, ship, scope (the superior's), junior, jscope } | nil (no seat, or the officer answers to you directly)
function A.BypassWho(st, token)
    if type(st) ~= "table" or not A.CorpsChainOf or not A.CorpsLayout then return nil end
    local c = A.CorpsChainOf(st, s(token))
    if type(c) ~= "table" or type(c.superior) ~= "table" or s(c.superior.t) == "" then return nil end
    local L = A.CorpsLayout()
    local sb, jb = L.byId[c.superiorBillet], L.byId[c.billet]
    local occ = st.seat and st.seat[c.billet] or nil
    return { tok = s(c.superior.t), name = s(c.superior.n), ship = s(c.superior.sid), scope = sb and s(sb.scope) or "",
             junior = s(occ and occ.n), jscope = jb and s(jb.scope) or "" }
end
-- pure: the record the superior keeps
function A.BypassFact(w, words, day)
    return "[direct order] On day " .. s(day) .. " the Commander ordered " .. s(w.junior) .. ((s(w.jscope) ~= "") and (" (" .. s(w.jscope) .. ")") or "")
        .. ' directly: "' .. s(words) .. '". It did not come through you. That ship is left to the order while it stands; plan the rest of your command around it.'
end
-- pure: does the officer speak up? never inside the cooldown; else character against a d20 -> speaks, need, why not
function A.BypassSpeaks(card, lastH, nowH, roll)
    lastH, nowH, roll = tonumber(lastH), tonumber(nowH) or 0, tonumber(roll) or 20
    local d = (type(card) == "table" and type(card.dnd) == "table") and card.dnd or {}
    local duty, nerve = tonumber(d.duty) or 5, tonumber(d.nerve) or 5
    local resent = tonumber(type(card) == "table" and card.resent) or 0
    local need = math.max(K.min, math.min(K.max, K.base + (duty - 5) + math.floor(resent / 2) + math.floor((nerve - 5) / 2)))
    if lastH and (nowH - lastH) < K.cooldownH then return false, need, "spoke up within the last " .. K.cooldownH .. " hours" end
    return roll <= need, need
end
-- pure: the Corps record line. own = for the officer's own briefing; else for the CORPS officer file
function A.BypassRecordLine(st, token, own)
    local r = (type(st) == "table" and type(st.chainrec) == "table") and st.chainrec[s(token)] or nil
    local t, a = tonumber(type(r) == "table" and r.t) or 0, tonumber(type(r) == "table" and r.a) or 0
    if t + a == 0 then return nil end
    local function n(v, one, many) return v .. " " .. ((v == 1) and one or many) end
    if own then
        return "YOUR CHAIN RECORD: " .. n(t, "order", "orders") .. " of the Commander's carried down your chain; " .. n(a, "order", "orders")
            .. " given by the Commander straight to an officer of yours - the Commander's right, and a record, not a grievance."
    end
    return "Chain: " .. n(t, "order", "orders") .. " carried down, " .. a .. " given around."
end
-- pure: an officer holds at most `keep` direct-order records - the oldest go (ten orders in one sitting are not ten memories)
function A.BypassTrim(card, keep)
    if type(card) ~= "table" or type(card.facts) ~= "table" then return 0 end
    keep = tonumber(keep) or K.keep
    local at = {}
    for i, f in ipairs(card.facts) do
        if type(f) == "table" and s(f.t):sub(1, 14) == "[direct order]" then at[#at + 1] = i end
    end
    local drop = #at - keep
    if drop <= 0 then return 0 end
    -- the oldest by the fact's own day, the earliest position first on a tie
    table.sort(at, function(x, y)
        local dx, dy = tonumber(card.facts[x].d) or 0, tonumber(card.facts[y].d) or 0
        if dx ~= dy then return dx < dy end
        return x < y
    end)
    local gone = {}
    for i = 1, drop do gone[at[i]] = true end
    local out = {}
    for i, f in ipairs(card.facts) do if not gone[i] then out[#out + 1] = f end end
    card.facts = out
    return drop
end
-- pure (588, live 587: asked who gave Bolo Bo his order, his superior said "the order originated from me" with the record in
-- her briefing): the newest direct-order record of each officer the Commander's line names rides on the line itself, and
-- leads with whose order it was -> lines for his message, newest first, at most max
-- 589 (live 588, raw dump: a true receipt "Bolo Bo already has a mission from Yannet Keppel" stood before it and the two were
-- merged into "the patrol I assigned to him"): the line keeps the Commander's order and the officer's own mission APART, says
-- the order may have ended, and gives the ship's present state from the fleet census (census = rows { name, order, state, sector })
function A.BypassFactsFor(facts, text, max, census)
    local low = " " .. s(text):lower():gsub("[^%a']+", " ") .. " "
    max = tonumber(max) or 2
    local hits = {}
    for i, f in ipairs(type(facts) == "table" and facts or {}) do
        local t = s(type(f) == "table" and f.t)
        local day, who, words = t:match('^%[direct order%] On day (%S+) the Commander ordered (.-) directly: "(.-)"%. It did not come through you')
        if who then
            local name = (who:gsub("%s*%b()$", ""))
            local named = false
            for part in name:lower():gmatch("[%a']+") do
                if #part >= 3 and low:find(" " .. part .. " ", 1, true) then named = true end
            end
            if named then hits[#hits + 1] = { name = name, day = day, words = words, d = tonumber(f.d) or 0, i = i } end
        end
    end
    table.sort(hits, function(a, b) if a.d ~= b.d then return a.d > b.d end return a.i > b.i end)
    local out, seen = {}, {}
    for _, h in ipairs(hits) do
        if not seen[h.name] and #out < max then
            seen[h.name] = true
            -- 590 (live 589: whose order was right, "right now" was not): the census says whether a direct order of the Commander's is
            -- in that ship's queue this minute (aic_order_priority: priority.max > 0 with nothing unknown) - the line states it
            local now, state = "", nil
            for _, o in ipairs(type(census) == "table" and census or {}) do
                if type(o) == "table" and s(o.name) == h.name and A.CorpsStatusOf then
                    now = s(A.CorpsStatusOf(o).text)
                    local p = type(o.priority) == "table" and o.priority or nil
                    if p and tonumber(p.unknown) == 0 then state = ((tonumber(p.max) or 0) > 0) and "on" or "ended" end
                end
            end
            local up, present = h.name:upper(), nil
            if state == "on" then
                present = " " .. up .. "'S SHIP THIS MINUTE (fleet census): " .. now .. ", and it carries the Commander's direct order now - what the"
                    .. " ship is doing this minute is the Commander's order, not your mission."
            elseif state == "ended" then
                present = " That order has ended: the ship carries no direct order of the Commander's now. " .. up
                    .. "'S SHIP THIS MINUTE (fleet census): " .. now .. "."
            else
                present = " It may have ended since." .. ((now ~= "") and (" " .. up .. "'S SHIP THIS MINUTE (fleet census): " .. now .. ".") or "")
            end
            out[#out + 1] = "ABOUT " .. up .. " - TWO SEPARATE THINGS, NEVER MERGE THEM. FIRST, THE COMMANDER'S OWN ORDER: on day "
                .. h.day .. " the Commander ordered " .. h.name .. ' directly, not through you - "' .. h.words .. '". Who gave that order: the'
                .. " Commander, never you." .. present .. " SECOND: a mission of yours that " .. h.name .. " holds is yours and is a"
                .. " different thing - name it separately, and never call the Commander's order yours."
                .. " Any earlier line of yours that says otherwise is out of date"
        end
    end
    return out
end
local function rec(st, tok)
    st.chainrec = type(st.chainrec) == "table" and st.chainrec or {}
    local r = st.chainrec[tok]
    if type(r) ~= "table" then r = { t = 0, a = 0 }; st.chainrec[tok] = r end
    return r
end
-- live: the officer says so, once, in their own voice (the plain record when no voice answers)
function A.BypassSpeak(w, words)
    local rank = (A.StoryRankTitle and A.StoryRankTitle(w.tok)) or ""
    if A.RankSenderTitle then rank = A.RankSenderTitle(w.tok, rank) end   -- 591: signed as the setting addresses an acting officer
    local label = ((rank ~= "") and (rank .. " ") or "") .. s(w.name)
    local title = "DIRECT ORDER NOTED - " .. s(w.junior)
    local body = label .. ((s(w.scope) ~= "") and (" (" .. s(w.scope) .. ")") or "") .. ": you ordered " .. s(w.junior)
        .. ((s(w.jscope) ~= "") and (" of " .. s(w.jscope)) or "") .. ' directly - "' .. s(words) .. '". That ship is left to your order while it stands,'
        .. " and the rest of the command is planned around it."
    local voiced = false
    if A.VoiceFrom then
        local okV, r = pcall(A.VoiceFrom, { token = w.tok, name = s(w.name), role = "the officer whose command " .. s(w.junior) .. " belongs to", officer = true },
            title, body, "normal", s(w.ship),
            "The commander gave an order straight to an officer under you, without passing it through you. Tell the commander, briefly and"
            .. " as your own character would, that you know of it and what it means for your command. You may say you would rather such"
            .. " orders came through you, or simply note it - your choice. No complaint about trust, no threat. One or two sentences.",
            label, "personnel")
        voiced = okV and r == true
    end
    if not voiced and AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = label, priority = "normal", cmdid = s(w.ship) })
    end
    log("SPOKE " .. label .. " about the order to " .. s(w.junior) .. (voiced and " (in their own words)" or " (plain)"))
    return voiced
end
-- live: you have just given this officer an order or a mission in conversation (aic_uix.lua, where the order set leaves)
function A.BypassOnPlayerOrder(ctx, text)
    local st = A._corps
    local tok = (A.ResolveNpcToken and type(ctx) == "table") and A.ResolveNpcToken(ctx) or nil
    if type(st) ~= "table" or not tok then return false end
    local w = A.BypassWho(st, tok)
    if not w then return false end
    local words = A.BypassQuote(text)
    if words == "" then return false end
    local once = w.tok .. "|" .. tok .. "|" .. words
    if A._bypassLast == once then return false end   -- the same line dispatched twice (a confirmation) is one order
    A._bypassLast = once
    local r = rec(st, w.tok)
    r.a = (tonumber(r.a) or 0) + 1   -- the count is kept at every setting: it tells nobody
    if A.CorpsSave then A.CorpsSave() end
    local mode = tonumber(A.BYPASS.mode) or 2
    local day = (A.GameDay and A.GameDay()) or 0
    log("AROUND " .. w.name .. " (" .. w.scope .. "): the Commander ordered " .. w.junior .. " directly - \"" .. words:sub(1, 90) .. "\" ["
        .. ((mode == 0) and "not told" or "told") .. "; given around " .. r.a .. ", carried down " .. (tonumber(r.t) or 0) .. "]")
    if mode == 0 then return true end
    local lane = A.MemLand or A.WithCard
    if not lane then return true end
    local fact = A.BypassFact(w, words, day)
    lane(w.tok, function(card)
        if type(card) ~= "table" then return end
        if A.AddCardFact then A.AddCardFact(card, fact:sub(1, 420), "game_observed", 11, "report") end
        A.BypassTrim(card)
        if mode >= 2 then
            local roll = math.random(1, 20)
            local speaks, need, why = A.BypassSpeaks(card, r.said, day, roll)
            log("ROLL " .. w.name .. ": d20 " .. roll .. " against " .. need .. (why and (" - " .. why) or "") .. " -> " .. (speaks and "speaks up" or "says nothing"))
            if speaks then
                r.said = day
                if A.CorpsSave then A.CorpsSave() end
                A.BypassSpeak(w, words)
            end
        end
    end)
    return true
end
-- live: an officer has issued a mission to an officer under them (aic_reports.lua MandateEvent "issued"): it went THROUGH them.
-- 591: counted here, where the engine confirms the hand-down. A delegation the engine skipped is no pass, and an officer who
-- only flies the order himself is not a link in the chain (587 counted that, and missed a hand-down made in conversation).
-- seed = the issuing officer's pilot seed; text = the mission as handed down; to = who received it. Once per mission.
function A.BypassPassed(seed, text, to)
    local st = A._corps
    seed = s(seed)
    if type(st) ~= "table" or seed == "" or seed == "nil" then return false end
    local tok = "npc" .. seed:gsub("%-", "m")
    local bid = type(st.by) == "table" and st.by[tok] or nil
    if not bid then return false end
    local key = tok .. "@" .. s(text):sub(1, 60)
    A._bypassSeen = A._bypassSeen or {}
    if A._bypassSeen[key] then return false end
    A._bypassSeen[key] = true
    local r = rec(st, tok)
    r.t = (tonumber(r.t) or 0) + 1
    if A.CorpsSave then A.CorpsSave() end
    log("THROUGH " .. s(type(st.seat) == "table" and st.seat[bid] and st.seat[bid].n) .. ": passed a mission down to " .. s(to)
        .. " [carried down " .. r.t .. ", given around " .. (tonumber(r.a) or 0) .. "]")
    return true
end

log("aic_bypass.lua loaded (mode " .. s(tonumber(A.BYPASS.mode)) .. ")")
