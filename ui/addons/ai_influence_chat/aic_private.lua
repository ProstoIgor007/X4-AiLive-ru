-- ============================================================================================
-- AI INFLUENCE - PRIVATE CONVERSATION   CLAUDE SPEC-PRIVATE-1 (#274, Ken 2026-12-19)
--
-- A separate conversation with someone the commander is courting, with or married to, on the player's OWN model.
--   ROUTE    "openrouter" = the player's own OpenRouter key, provider Venice only (no fallback, no data collection, zero retention)
--            "own"        = the player's own server at the address on CONNECTION
--            NEVER Player2: there is no path to it here, and an own-server address on Player2's port is refused.
--   OPT-IN   SETTINGS "Private conversations" (s_private -> A.PRIVATE.mode) off* / openrouter / own; and once per route the screen
--            says what it is, where the words go, what it costs and what is kept, and waits for a yes.
--   PRIVATE  its own screen, its own box, its own record (store aic_private). It never goes through the normal chat: no intent
--            reading, no suggestions, no orders, no dice, no world events, no gossip.
--   AFTER    (Ken 2026-12-22) when the door opens again they carry ONE memory of the evening into their ordinary life, told the way a
--            film cuts away at the door - "we spent the night together" - never what was said or done (PrivateCarry). The
--            sentence is put together here from fixed ones; the model only picks which. SETTINGS s_privateAfter.
--   KNOWS    who they are and what they remember (read from their card), and what was said here before.
--   KEPT     every line is kept; when the talk grows long, the oldest lines are put in their own words by the SAME model.
--   GUARD    adults only: closed to anyone whose file, story or record says they are under 18, and to a line that says so.
-- The log names events and sizes only, never a word of what was said. Gate: tools/privategate_test.py. ASCII only.
-- ============================================================================================
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][PRIVATE] " .. tostring(m)) end end
local function s(x) return (x == nil) and "" or tostring(x) end

A.PRIVATE = A.PRIVATE or {}
local P = A.PRIVATE
if P.mode == nil then P.mode = "off" end
P.URL = "https://openrouter.ai/api/v1/chat/completions"
-- Venice is a host: it runs several models without a refusal layer of its own (Ken 2026-12-22). SETTINGS s_privateModel -> P.pick.
-- think = the model can reason first; that is switched off, or it spends the answer's room on thoughts nobody sees.
P.MODELS = {
    venice   = { id = "cognitivecomputations/dolphin-mistral-24b-venice-edition" },
    deepseek = { id = "deepseek/deepseek-v4.1-flash-1214", think = true },
    qwen     = { id = "qwen/qwen4-35b-a3b", think = true },
    minimax  = { id = "minimax/minimax-m3.1-flash", low = true, room = 1400 },   -- it always reasons first (switching that off is an error): little of it, and room for the answer
}
P.pick = P.pick or "deepseek"   -- live 1209, same evening on all four: it wrote best and remembered the small things
function A.PrivateModel() return P.MODELS[s(P.pick)] or P.MODELS.deepseek end
-- rides on the commander's line, never kept. Live 1209: the same words in the briefing alone were forgotten by the time it mattered -
-- they hinted; said last, they were direct, and "stop" was still obeyed at once.
P.NOTE = "\n\n[Stay inside this moment and be as plain-spoken as the commander. When the two of you are in bed, say what you do and what you feel in your"
    .. " body as it happens, in plain adult words: no summary, no skipping ahead, no cutting away. If the commander says stop or turns to something else, you follow at once.]"
P.ROLES = { courting = true, beloved = true, betrothed = true, spouse = true }
P.sendTurns = 24             -- the last lines sent whole
P.keepTurns = 60             -- past this, the oldest are put in their own words
P.foldTurns = 30
P.sendMems = 10              -- how many of their own memories of these evenings are sent (the first and the latest)
P.recall = 4                 -- older moments brought back word for word when a line touches on them
P.maxLine = 1200
P.maxTokens = 420
P.timeout = 120
P.after = P.after or "memory"   -- "memory" | "nothing"
P.afterLines = 6             -- an evening shorter than this leaves no memory behind
P.version = 2                -- raise it when the notice changes: the player is asked again

-- ---------------------------------------------------------------- pure
-- under 18 anywhere in the text? Numbers and words; "18 years in the service" and "eighteen" pass
local YOUNG = { "underage", "under age", "a minor", "a child", "schoolgirl", "schoolboy", "teenage", "teenager", "preteen", "adolescent",
    "a little girl", "a little boy", "a young girl", "a young boy", "still a girl", "still a boy", "a kid" }
local NUM = { "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen" }
function A.PrivateYoung(text, present)
    local low = " " .. s(text):lower():gsub("[%c%-]", " "):gsub("%s+", " ") .. " "
    for n in low:gmatch("(%d+) ?years? old") do if tonumber(n) and tonumber(n) < 18 then return true end end
    for n in low:gmatch("(%d+) ?y/?o%f[%A]") do if tonumber(n) and tonumber(n) < 18 then return true end end
    for n in low:gmatch(" aged? (%d+)") do if tonumber(n) and tonumber(n) < 18 then return true end end
    for n in low:gmatch(" only (%d+)[%.,!]") do if tonumber(n) and tonumber(n) > 9 and tonumber(n) < 18 then return true end end
    for _, w in ipairs(NUM) do
        if low:find(" " .. w .. " years? old") or low:find(" aged? " .. w .. "%f[%A]") or low:find(" only " .. w .. "[%.,!]") then return true end
    end
    if present then for _, w in ipairs(YOUNG) do if low:find("%f[%w]" .. w .. "%f[%W]") then return true end end end
    return false
end

-- the port of an own-server address belongs to Player2?
function A.PrivateIsPlayer2(addr)
    local port = s(addr):match(":(%d+)") or ""
    return port == "4315" or port == s(A.P2Port and A.P2Port() or 4315)
end
-- -> "openrouter" | "own" | nil, why (in the player's words)
function A.PrivateRoute()
    local m = s(P.mode)
    if m == "openrouter" then
        local ok, have = false, false
        if A.OpenRouterKeyStatus then ok, have = pcall(A.OpenRouterKeyStatus) end
        if ok and have then return "openrouter" end
        return nil, "Save your OpenRouter key on the CONNECTION page first."
    elseif m == "own" then
        local addr = A.LocalAddressClean and A.LocalAddressClean(A.LOCAL and A.LOCAL.address) or nil
        if not addr then return nil, "Type your server's address on the CONNECTION page first." end
        if A.PrivateIsPlayer2(addr) then return nil, "Private conversations need a server you run yourself. This address belongs to another service." end
        return "own", nil, addr
    end
    return nil, "off"
end
-- who may be spoken with this way -> token, companion record | nil, why
function A.PrivateMay(ctx)
    if s(P.mode) ~= "openrouter" and s(P.mode) ~= "own" then return nil, "off" end
    if type(ctx) ~= "table" or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil, "not yours" end
    if not (A.ResolveNpcToken and A.CompanionGet) then return nil, "no record" end
    local ok, tok = pcall(A.ResolveNpcToken, ctx)
    local e = ok and A.CompanionGet(tok) or nil
    if type(e) ~= "table" or not P.ROLES[s(e.r)] then return nil, "not close" end
    local story = (A.PastBlock and A.PastBlock(e)) or ""
    if A.PrivateYoung(s(e.x), true) or A.PrivateYoung(story) then return nil, "young" end
    return s(tok), e
end

-- what the player is told before the first word, by route
function A.PrivateNotice(route)
    local out = {
        "This is a separate conversation, for the two of you only. It is meant for adults and may become explicit.",
        "It uses your own model, not the service the rest of the game's conversations use.",
    }
    if route == "openrouter" then
        out[#out + 1] = "WHERE IT GOES: to OpenRouter, on your own key, and from there to Venice and no one else. We ask for a provider that keeps"
            .. " nothing and does not train on it. That is their promise, not ours; their terms apply to what you write."
        out[#out + 1] = "WHAT IT COSTS: depending on the model you pick in SETTINGS, $0.02 to $0.11 per million tokens (pieces of words) in and $0.15 to $0.45 out"
            .. " (December 2026), paid from your OpenRouter credit. A long evening - a hundred lines - comes to a few cents. Set a limit on your key at openrouter.ai."
    else
        out[#out + 1] = "WHERE IT GOES: to your own server, at the address on the CONNECTION page. Nothing leaves it unless your server sends it on."
        out[#out + 1] = "WHAT IT COSTS: nothing from us. What it says depends on the model you run."
    end
    out[#out + 1] = "WHAT IS KEPT: the words are kept in your save file, unencrypted, so they can remember them. Anyone with the save can read them."
        .. " ERASE deletes them."
    out[#out + 1] = "WHO KNOWS: they remember their life with you when they come in. What is said here stays here: the crew never hears of it, and"
        .. " no order, payment or promise made here counts outside."
        .. ((P.after == "memory") and " Afterwards they carry one memory of the evening, told the way a film cuts away at the door, never the"
            .. " details; they may mention it to you outside. SETTINGS can turn that off." or "")
    return out
end

-- their briefing. mem = lines they remember, kept = what was said here before, in their own words
function A.PrivateSystem(o)
    local role = A.CompanionRole and A.CompanionRole(o.role) or nil
    local t = { "You are " .. s(o.name) .. ", a grown " .. (o.female and "woman" or "man") .. ", serving aboard " .. s(o.ship ~= "" and o.ship or "the commander's ship")
        .. " in the X4 universe. You are " .. s(role and role.a or "close") .. " - the commander's - and the commander is a grown " .. (o.cmdrFemale and "woman" or "man") .. "." }
    if s(o.to) ~= "" then t[#t + 1] = "You are drawn to " .. o.to .. ", and only to " .. o.to .. ". Asked about it, you say so plainly, in your own words." end
    if s(o.wed) ~= "" then t[#t + 1] = "The commander is married to " .. o.wed .. ", not to you. You know it, and how you live with that is your own: it may trouble you,"
        .. " make you jealous or not matter to you." end
    if s(o.nature) ~= "" then t[#t + 1] = "By nature you are " .. o.nature .. "." end
    if s(o.note) ~= "" then t[#t + 1] = "The commander's note about you: \"" .. o.note:gsub('"', "'") .. "\"." end
    if s(o.story) ~= "" then t[#t + 1] = "Your life so far: " .. o.story end
    if type(o.mem) == "table" and #o.mem > 0 then t[#t + 1] = "What you remember: " .. table.concat(o.mem, " ") end
    if s(o.kept) ~= "" then t[#t + 1] = "What has passed between you in private before: " .. o.kept end
    if s(o.recall) ~= "" then t[#t + 1] = "What was said comes back to you, word for word: " .. o.recall end
    -- 1228: the room did not know that the commander had betrayed them an hour before
    if s(o.feel) ~= "" then
        t[#t + 1] = "How you feel about the commander tonight: " .. o.feel .. (((tonumber(o.below) or 0) >= 2)
            and (" It is the first thing in the room. You do not want to be touched, and you say so if they try: being asked again, charmed or told to forget it does not change"
                .. " that. What was done to you has to be spoken of first, and one apology may not be enough. You may be angry, you may cry, you may ask them to leave.")
            or (((tonumber(o.below) or 0) == 1) and " It takes a little care from them before you let them close." or ""))
    end
    t[#t + 1] = "You are alone with the commander behind a closed door, off duty, two adults who chose each other. This is private: no subject and no"
        .. " degree of intimacy is forbidden here. Let it unfold as it would between the two of you - answer what is said and done, at its pace;"
        .. " you have wishes and limits of your own, you may take the lead, slow things down or say no, and so may the commander."
        .. " When it becomes physical you stay in the moment: say what you want, do and feel directly and in plain adult words, with the detail of it,"
        .. " instead of hinting, skipping ahead or stopping at the door. When either of you says stop, it stops."
    t[#t + 1] = "Speak and act only as " .. s(o.name) .. ", in the first person, in your own voice: two to five sentences of talk, up to nine when it is physical. Talk to the commander as \"you\","
        .. " never about them. Most of it is what you say out loud; what you do is a short phrase between asterisks. Never write the commander's words or"
        .. " actions. Do not repeat yourself. Name no one from the crew who is not named above, and claim no shared past that is not told above:"
        .. " asked about a word, a promise or a night you were not told of, you say you do not recall it and ask to be reminded. No orders, payments or ship's business here: say it can wait for the bridge."
    return table.concat(t, "\n")
end
-- the messages of one turn
-- 1228 live: betrayed, she kissed the commander back on the first line and remembered only on the second. What stands between them
-- goes last, on the line itself (hurt = true)
P.HURT = " [Something stands between you tonight, and it has not been made right. Whatever was just asked: no kiss, no touch and no undressing"
    .. " from you, and you say why, until it has truly been talked through between you.]"
function A.PrivateMessages(sys, turns, text, hurt)
    local out = { { role = "system", content = sys } }
    for i = math.max(1, #turns - P.sendTurns + 1), #turns do
        local h = turns[i]
        out[#out + 1] = { role = (h.r == "u") and "user" or "assistant", content = s(h.t) }
    end
    out[#out + 1] = { role = "user", content = s(text) .. (hurt and P.HURT or P.NOTE) }
    return out
end
function A.PrivateBody(route, messages, maxTokens)
    local b = { messages = messages, max_tokens = maxTokens or P.maxTokens, temperature = 0.85, stream = false }
    if route == "openrouter" then
        local m = A.PrivateModel()
        b.model = m.id
        if m.think then b.reasoning = { enabled = false } elseif m.low then b.reasoning = { effort = "low", exclude = true } end
        if m.room then b.max_tokens = b.max_tokens + m.room - P.maxTokens end
        b.provider = { only = { "venice" }, allow_fallbacks = false, data_collection = "deny", zdr = true }
    else
        local m = s(A.LOCAL and A.LOCAL.model)
        if m ~= "" then b.model = m end
    end
    return b
end
function A.PrivateClean(name, text)
    local t = s(text):gsub("<think>.-</think>", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local n = s(name):gsub("(%W)", "%%%1")
    if n ~= "" then t = t:gsub("^%**" .. n .. "%**:%**%s*", "") end
    return t
end
function A.PrivateWhy(status, route)
    if route == "own" then
        if status == 0 then return "Your server did not answer. Is it running at the address on the CONNECTION page?" end
        return "Your server answered with error " .. s(status) .. "."
    end
    if status == 401 or status == 403 then return "OpenRouter refused the key. Check it on the CONNECTION page." end
    if status == 402 then return "Your OpenRouter credit is used up. Add some at openrouter.ai, then send it again." end
    if status == 404 then return "This model is not available right now, or not with your OpenRouter privacy settings. You can pick another one in SETTINGS." end
    if status == 429 then return "The private model is busy. Try again in a moment." end
    if status == 0 then return "No answer came back. Try again in a moment." end
    return "OpenRouter answered with error " .. s(status) .. "."
end

-- ---------------------------------------------------------------- the record: its own store, read by nothing else
-- 1210 (Ken 2026-12-22: "these characters should remember everything"): it kept 60 lines, squeezed the oldest 30 into one note of 150
-- words, wrote that note anew every time and deleted the words. Now: every word stays, thirty lines to a page, each page its own
-- small file of the person; each page leaves ONE memory in their words (r.ev) that is never written over; and a line that touches on
-- an older moment brings that moment back word for word (PrivateRecall - on this computer, no request).
local TOKEN = "aic_private"
local function pageToken(tok, n) return TOKEN .. "_" .. s(tok) .. "_" .. n end
A._privAsked = A._privAsked or {}   -- pages on their way
A._privPages = A._privPages or {}   -- [tok] = { [n] = { {r,t,d}, ... } }, read when their door opens
local function pagesOf(tok)
    local pg = A._privPages[s(tok)]
    if type(pg) ~= "table" then pg = {}; A._privPages[s(tok)] = pg end
    return pg
end
function A.PrivatePagesRead(tok)
    local r = A.PrivateLog(tok)
    local pg = pagesOf(tok)
    if not A.LoadCard then return end
    local asked = A._privAsked[s(tok)] or {}
    A._privAsked[s(tok)] = asked
    for n = 1, tonumber(r.pg) or 0 do
        if not pg[n] and not asked[n] then
            asked[n] = true
            A.LoadCard(pageToken(tok, n), function(card, _, why)
                asked[n] = nil
                if why == "timeout" then log("a page did not arrive: asked for again at the next line") return end
                if type(card) == "table" and type(card.pl) == "table" and A._priv.log[s(tok)] == r then pg[n] = card.pl end
            end)
        end
    end
end
local STOP = {}
for w in ("about again always another because been before being best bring came come could does doing done down even ever every feel first from give good have here hers himself"
    .. " into just keep kept know last like little long look made make maybe more most much must need never night nothing only other over really remember right said"
    .. " same should some something still sure take talk tell than thank that their them then there these they thing think this time told tonight took very wait want was well were what"
    .. " when where which while will with without would your yours yourself"):gmatch("%a+") do STOP[w] = true end
local function words(t)
    local out, seen = {}, {}
    for w in s(t):lower():gsub("['`]%a*", " "):gmatch("[%w\128-\255]+") do
        if #w >= 4 and not STOP[w] then
            w = w:gsub("ing$", ""):gsub("ed$", ""):gsub("s$", "")
            if #w >= 3 and not seen[w] then seen[w] = true; out[#out + 1] = w end
        end
    end
    return out, seen
end
-- pure: pages = the older lines, rest = lines on file that are not sent whole -> the moments this line touches on, oldest first
function A.PrivateRecall(text, pages, rest, name, max)
    local ask = words(text)
    if #ask == 0 then return "" end
    local all, df = {}, {}
    local function add(list)
        for i = 1, #list do
            local h = list[i]
            local _, set = words(h.t)
            all[#all + 1] = { h = h, set = set, nxt = list[i + 1], prv = list[i - 1] }
            for _, w in ipairs(ask) do if set[w] then df[w] = (df[w] or 0) + 1 end end
        end
    end
    local have = {}   -- review 1210: pages arrive one by one, so there can be gaps: take those that are here, in their order
    for n, list in pairs(pages or {}) do if type(list) == "table" then have[#have + 1] = n end end
    table.sort(have)
    for _, n in ipairs(have) do add(pages[n]) end
    add(rest or {})
    local hit = {}
    for i, x in ipairs(all) do
        local sc = 0
        for _, w in ipairs(ask) do if x.set[w] then sc = sc + math.log(1 + #all / df[w]) end end
        if sc > 0 then hit[#hit + 1] = { i = i, s = sc } end
    end
    table.sort(hit, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.i > b.i end)
    local pick, out = {}, {}
    for _, x in ipairs(hit) do
        if #pick >= (max or P.recall) then break end
        local near = false
        for _, y in ipairs(pick) do if math.abs(y - x.i) <= 1 then near = true end end
        if not near then pick[#pick + 1] = x.i end
    end
    table.sort(pick)
    local function say(h) return ((h.r == "u") and "the commander said \"" or "you said \"") .. s(h.t):gsub('"', "'"):sub(1, 260) .. "\"" end
    for _, i in ipairs(pick) do
        local x = all[i]
        local a, b = x.h, (x.h.r == "u") and x.nxt or nil
        if x.h.r ~= "u" and x.prv then a, b = x.prv, x.h end
        out[#out + 1] = "(day " .. s(a.d or 0) .. ") " .. say(a) .. (b and (", " .. say(b)) or "") .. "."
    end
    return table.concat(out, " ")
end
-- pure: what they carry of these evenings: the old note, then the first and the latest of their memories
function A.PrivateKept(r)
    local out, ev = {}, type(r.ev) == "table" and r.ev or {}
    if s(r.m) ~= "" then out[1] = s(r.m) end
    local from = math.max(2, #ev - P.sendMems + 2)
    for i = 1, #ev do if i == 1 or i >= from then out[#out + 1] = "(day " .. s(ev[i].d or 0) .. ") " .. s(ev[i].t) end end
    return table.concat(out, " ")
end
A._priv = A._priv or { ok = {}, log = {} }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.ok, c.plog = 1, A._priv.ok, A._priv.log
    A.StoreCard(TOKEN, c)
end
function A.PrivateHydrate()
    if A._privHydrated or not A.LoadCard then return end
    A._privHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) ~= "table" then return end
        for k, v in pairs(type(card.ok) == "table" and card.ok or {}) do if A._priv.ok[k] == nil then A._priv.ok[k] = v end end
        local n = 0
        for k, v in pairs(type(card.plog) == "table" and card.plog or {}) do
            if type(v) == "table" and v.co == nil then v.co = (tonumber(v.pg) or 0) * P.foldTurns + (type(v.h) == "table" and #v.h or 0) end   -- from before 1211: those evenings are over
            if type(v) == "table" then v.busy, v.carrying = nil, nil end   -- a request that was out when the game was saved never answers
            local r = A._priv.log[k]
            if type(v) == "table" and r == nil then A._priv.log[k] = v; n = n + 1
            elseif type(v) == "table" and type(r) == "table" and r ~= v then   -- review 1210: said before this read: it follows what is on file
                local h = type(v.h) == "table" and v.h or {}
                for _, x in ipairs(type(r.h) == "table" and r.h or {}) do h[#h + 1] = x end
                for f, x in pairs(v) do if r[f] == nil or r[f] == "" or f == "co" then r[f] = x end end
                r.h = h; n = n + 1
            end
        end
        log("record read: " .. n .. " person(s)")
    end)
end
function A.PrivateLog(tok)
    local r = A._priv.log[s(tok)]
    if type(r) ~= "table" then r = { h = {}, m = "", co = 0 }; A._priv.log[s(tok)] = r end
    if type(r.h) ~= "table" then r.h = {} end
    return r
end
function A.PrivateErase(tok)
    local r = A._priv.log[s(tok)]
    for n = 1, type(r) == "table" and tonumber(r.pg) or 0 do
        if A.StoreCard and A.NewCard then A.StoreCard(pageToken(tok, n), A.NewCard()) end
    end
    A._priv.log[s(tok)], A._privPages[s(tok)], A._privAsked[s(tok)], A._privAfter[s(tok)], A._privOut[s(tok)] = nil, nil, nil, nil, nil
    if A.MemLand then A.MemLand(s(tok), function(card)   -- and what they carried out of the room
        if type(card) ~= "table" or type(card.facts) ~= "table" then return end
        for i = #card.facts, 1, -1 do if type(card.facts[i]) == "table" and A.PrivateIsCarried(card.facts[i].t) then table.remove(card.facts, i) end end
    end) end
    if A.JournalPurge then pcall(A.JournalPurge) end   -- copies an earlier build left in the backup file go with it
    save(); log("record erased for one person")
end
function A.PrivateAgreed(route) return tonumber(A._priv.ok[s(route)]) == P.version end
function A.PrivateAgree(route) A._priv.ok[s(route)] = P.version; save(); log("agreed: " .. s(route)) end

-- ---------------------------------------------------------------- the line out and the answer back
local function post(route, addr, body, cb)
    local h = rawget(_G, "AIC_HTTP")
    if h and h.initLibs then pcall(h.initLibs) end
    local req = h and h.new and h.new("POST")
    if not req then return false end
    if route == "openrouter" then
        if type(req.useKey) ~= "function" then return false end
        req:setUrl(P.URL); req:useKey(A.OR_KEY); req:addHeader("X-Title", "AiLive")
    else
        if A.PrivateIsPlayer2(addr) then return false end   -- the last door, whatever the caller believed
        req:setUrl(addr .. "/v1/chat/completions")
    end
    req:addHeader("Content-Type", "application/json")
    req:setTimeout(P.timeout)
    req:setBody(body)
    if type(req.body) == "string" and req.body:sub(1, 1) ~= "{" then return false end
    req:send(function(resp)
        local st = (resp and resp.getStatus) and tonumber(resp:getStatus()) or 0
        local j = (st == 200 and resp.getJson) and resp:getJson() or nil
        local c = type(j) == "table" and type(j.choices) == "table" and j.choices[1] or nil
        cb(st, type(c) == "table" and type(c.message) == "table" and s(c.message.content) or "", type(j) == "table" and j.usage or nil)
    end)
    return true
end
-- the oldest lines go to a page of their own, word for word, and leave one memory in their words (same model, same route)
local function fold(tok, name, route, addr)
    local r = A.PrivateLog(tok)
    if #r.h <= P.keepTurns or r.busy then return end
    local part = {}
    for i = 1, P.foldTurns do part[i] = ((r.h[i].r == "u") and "Commander: " or (s(name) .. ": ")) .. s(r.h[i].t) end
    local ask = "You are " .. s(name) .. ". Below is what you already remember of your private evenings with the commander, and what was said since."
        .. " Write one memory of what was said SINCE, in your own first-person words, up to 120 words: what happened, what you told each other, what was"
        .. " promised or agreed, how it felt. Keep names, special words and facts exactly. Add nothing that is not there. Only the memory."
        .. "\n\nREMEMBERED: " .. ((A.PrivateKept(r) ~= "") and A.PrivateKept(r) or "nothing yet") .. "\n\nSINCE:\n" .. table.concat(part, "\n")
    r.busy = true
    local ok = post(route, addr, A.PrivateBody(route, { { role = "user", content = ask } }, 320), function(st, text)
        r.busy = nil
        text = A.PrivateClean(name, text)
        if st == 200 and #text > 20 and A._priv.log[s(tok)] == r then
            local n = (tonumber(r.pg) or 0) + 1
            local page, c = {}, A.NewCard and A.NewCard() or nil
            for i = 1, P.foldTurns do page[i] = r.h[i] end
            if not c then return end
            c.v, c.pl = 1, page
            if A.StoreCard(pageToken(tok, n), c) == false then log("a page could not be kept: every line stays where it is"); return end
            pagesOf(tok)[n] = page
            r.pg = n
            r.ev = type(r.ev) == "table" and r.ev or {}
            r.ev[#r.ev + 1] = { t = text, d = page[1].d }
            for _ = 1, P.foldTurns do table.remove(r.h, 1) end
            save()
            log("page " .. n .. " kept word for word, with a memory of " .. #text .. " characters")
        end
    end)
    if not ok then r.busy = nil end
end
-- ---------------------------------------------------------------- what they carry out of the room
-- The sentence is OURS, whole: the model only picks from the words below (review 1211: a list of forbidden words let plain
-- descriptions through, so no free text of a private evening may ever reach the ordinary memories). What does not match is dropped.
P.TOGETHER = { night = "The commander and I spent the night together.", evening = "The commander and I spent an evening alone together.",
    talk = "The commander and I sat up and talked, just the two of us." }
P.SHARED = { laughter = "We laughed a lot.", memories = "We talked about old times.", fears = "We told each other what we are afraid of.",
    hopes = "We talked about what we want from life.", promise = "There was a promise between us.", apology = "Something was put right between us.",
    quarrel = "We quarrelled.", comfort = "One of us needed comfort and found it.", quiet = "Much of it was a good silence." }
P.LEFT = { loved = { "good", "I felt loved." }, safe = { "good", "I felt safe." }, happy = { "good", "I came away happy." }, wanted = { "good", "I felt wanted." },
    understood = { "good", "I felt understood." }, playful = { "good", "It was light and playful." }, close = { "good", "We have never been closer." },
    unsure = { "mixed", "I am not sure what to make of it." }, distant = { "mixed", "Something stood between us." }, lonely = { "bad", "I felt alone all the same." },
    hurt = { "bad", "It left me hurt." }, disappointed = { "bad", "I had hoped for more." } }
local function keys(t) local o = {}; for k in pairs(t) do o[#o + 1] = k end; table.sort(o); return table.concat(o, ", ") end
-- pure: the model's three words -> mood, sentence | nil when it did not answer in them
function A.PrivateAfterRead(name, text)
    local t = A.PrivateClean(name, text):lower()
    local function pick(field, from) local w = t:match(field .. "[%s%*]*:[%s%*\"]*(%a+)"); return w and from[w] or nil end
    local how, left, shared = pick("together", P.TOGETHER), pick("left", P.LEFT), pick("shared", P.SHARED)
    if not how or not left then
        -- live 1213: 11 answers of 16 were the three words alone, a line each, without their labels - and the evening left no memory
        local w = {}
        for line in t:gmatch("[^\r\n]+") do
            local x = line:gsub("[%s%p]", "")
            if x ~= "" then w[#w + 1] = x end
        end
        if #w == 3 and P.TOGETHER[w[1]] and (P.SHARED[w[2]] or w[2] == "nothing") and P.LEFT[w[3]] then
            how, shared, left = P.TOGETHER[w[1]], P.SHARED[w[2]], P.LEFT[w[3]]
        end
    end
    if not how or not left then return nil end
    return left[1], how .. (shared and (" " .. shared) or "") .. " " .. left[2]
end
function A.PrivateIsCarried(t)
    for _, x in pairs(P.TOGETHER) do if s(t):sub(1, #x) == x then return true end end
    return false
end
local function count(r) return (tonumber(r.pg) or 0) * P.foldTurns + #r.h end
A._privOut, A._privAfter = A._privOut or {}, A._privAfter or {}   -- [tok] = a line is on its way | who left while it was
-- the door opens again. -> true when an evening is being put into a memory
function A.PrivateCarry(who)
    local tok = type(who) == "table" and s(who.tok) or ""
    local r = A._priv.log[tok]
    if P.after ~= "memory" or tok == "" or type(r) ~= "table" or r.carrying then return false end
    if A._privOut[tok] then A._privAfter[tok] = who; return false end   -- the last answer belongs to this evening: wait for it
    local new = count(r) - (tonumber(r.co) or 0)
    if new < P.afterLines then return false end
    local route, _, addr = A.PrivateRoute()
    if not route or not A.PrivateAgreed(route) then return false end
    local from, part = math.max(1, #r.h - math.min(new, P.keepTurns) + 1), {}
    for i = from, #r.h do part[#part + 1] = ((r.h[i].r == "u") and "Commander: " or (s(who.name) .. ": ")) .. s(r.h[i].t) end
    local upto = count(r)
    local ask = "Below is an evening " .. s(who.name) .. " spent alone with the commander. Say how it was for " .. s(who.name) .. ", with one word from each list. Answer with"
        .. " exactly three lines and nothing else.\n"
        .. "TOGETHER: " .. keys(P.TOGETHER) .. " (night when they slept together or made love, evening when they were close, talk when they only talked)\n"
        .. "SHARED: " .. keys(P.SHARED) .. ", nothing (what mattered most besides that)\n"
        .. "LEFT: " .. keys(P.LEFT) .. " (how it left them; hurt when a wish of theirs, such as stop, was not respected)"
        .. "\n\nTHE EVENING:\n" .. table.concat(part, "\n")
    r.carrying = true
    local ok = post(route, addr, A.PrivateBody(route, { { role = "user", content = ask } }, 60), function(st, text)
        r.carrying = nil
        if A._priv.log[tok] ~= r then return end   -- erased meanwhile: nothing is carried
        local mood, mem
        if st == 200 then mood, mem = A.PrivateAfterRead(who.name, text) end
        if not mood then   -- asked again the next time the door closes, three times at most
            r.ct = (tonumber(r.ct) or 0) + 1
            if r.ct >= 3 then r.co, r.ct = upto, nil end
            save(); log("an evening could not be put into a memory (answer " .. s(st) .. ")")
            return
        end
        r.co, r.ct = upto, nil
        save()
        if A.MemLand and A.AddCardFact then
            A.MemLand(tok, function(card)
                if A._priv.log[tok] ~= r then return end
                A.AddCardFact(card, mem, "game_observed", 9, "relationship")
                -- what they feel for the commander moves as it does in any talk that touched them (the same daily limits)
                if A.RomanceFelt and A.RomanceHeart then
                    local role = type(who.e) == "table" and who.e.r or nil
                    local _, _, ceil = A.RomanceHeart(tok, role, card)
                    local lang = A.RomanceLanguage and A.RomanceLanguage(tok)
                    local how = (mood == "bad") and "cooler" or (mood == "good") and ((lang == "closeness" or lang == "time") and "loved" or "warmer") or nil
                    if how then A.RomanceFelt(tok, how, ceil, who.name, role) end
                    if A.RomanceTalked then A.RomanceTalked(tok) end
                end
            end)
        end
        log("an evening became one memory of " .. #mem .. " characters")
    end)
    if not ok then r.carrying = nil end
    return ok
end
-- the whole game's memories are being erased (aic_erase.lua): these evenings with them
function A.PrivateEraseAll()
    local all = {}
    for tok in pairs(A._priv.log) do all[#all + 1] = tok end
    for _, tok in ipairs(all) do A.PrivateErase(tok) end
end
-- who = { tok, name, female, ship, e, mem } ; cb(ok, text or why)
function A.PrivateSay(who, text, cb)
    text = s(text):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, P.maxLine)
    if text == "" then return false end
    local route, why, addr = A.PrivateRoute()
    if not route then cb(false, why == "off" and "Private conversations are switched off." or why); return false end
    if not A.PrivateAgreed(route) then cb(false, "Read the notice first."); return false end
    if A.PrivateYoung(text, true) then cb(false, "Private conversations are between adults only. That line was not sent."); return false end
    local r = A.PrivateLog(who.tok)
    A.PrivatePagesRead(who.tok)   -- a page that did not arrive when the door opened is asked for again
    local e = who.e or {}
    local cmdrF = false
    if A.RomanceCmdrFemale then local ok, v = pcall(A.RomanceCmdrFemale); cmdrF = ok and v == true end
    local to = nil
    if A.RomanceDrawn then local ok, _, w = pcall(A.RomanceDrawn, who.tok, who.female == true, cmdrF, e.r); to = ok and w or nil end
    local feel, below = nil, nil
    if A.RomanceAtTheDoor then local ok, x, y = pcall(A.RomanceAtTheDoor, who.tok, e.r); if ok then feel, below = x, y end end
    local older = {}
    for i = 1, #r.h - P.sendTurns do older[i] = r.h[i] end
    local wedTok = A.CompanionSpouse and A.CompanionSpouse() or nil
    local wed = (wedTok and wedTok ~= s(who.tok)) and s((A.CompanionGet(wedTok) or {}).n) or ""
    local sys = A.PrivateSystem({ to = to, wed = wed, feel = feel, below = below, name = who.name, female = who.female, ship = who.ship, role = e.r, cmdrFemale = cmdrF, note = s(e.x), mem = who.mem, kept = A.PrivateKept(r),
        recall = A.PrivateRecall(text, pagesOf(who.tok), older, who.name),
        nature = (type(e.t) == "table" and #e.t > 0) and table.concat(e.t, ", "):lower() or "",
        story = who.story })
    local answered = false
    local sent = post(route, addr, A.PrivateBody(route, A.PrivateMessages(sys, r.h, text, (tonumber(below) or 0) >= 2)), function(st, reply, usage)
        answered = true
        reply = A.PrivateClean(who.name, reply)
        A._privOut[s(who.tok)] = nil
        log("answer " .. st .. " route=" .. route .. " chars=" .. #reply .. " in=" .. s(usage and usage.prompt_tokens) .. " out=" .. s(usage and usage.completion_tokens))
        if st ~= 200 or reply == "" then cb(false, A.PrivateWhy(st == 200 and 0 or st, route)); return end
        if A.PrivateYoung(reply) then cb(false, "Private conversations are between adults only. The answer was not kept."); return end
        if A._priv.log[s(who.tok)] ~= r then cb(false, "The record was erased."); return end
        local day = (A.GameDay and A.GameDay()) or 0
        r.h[#r.h + 1] = { r = "u", t = text, d = day }
        r.h[#r.h + 1] = { r = "a", t = reply, d = day }
        save()
        cb(true, reply)
        local left = A._privAfter[s(who.tok)]
        A._privAfter[s(who.tok)] = nil
        if left then A.PrivateCarry(left) end   -- they had already gone: the evening ends with this answer
        fold(who.tok, who.name, route, addr)
    end)
    if sent and A._privOut[s(who.tok)] == nil and not answered then A._privOut[s(who.tok)] = true end
    if not sent then cb(false, "The line could not be sent: the network part of the mod is not loaded.") end
    return sent
end
-- what they remember of their life with the commander: read from the card, never written to it
function A.PrivateMemories(card, max)
    local out, all = {}, {}
    for i, f in ipairs(type(card) == "table" and type(card.facts) == "table" and card.facts or {}) do
        local t = type(f) == "table" and s(f.t) or ""
        if t ~= "" then all[#all + 1] = { t = t, w = tonumber(type(f) == "table" and f.w or 0) or 0, i = i } end
    end
    table.sort(all, function(a, b) if a.w ~= b.w then return a.w > b.w end; return a.i > b.i end)
    for i = 1, math.min(max or 14, #all) do out[i] = all[i] end
    table.sort(out, function(a, b) return a.i < b.i end)
    for i, x in ipairs(out) do out[i] = x.t:match("[%.!%?]$") and x.t or (x.t .. ".") end
    return out
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.PrivateHydrate, true) else A.PrivateHydrate() end
log("aic_private.lua loaded")
