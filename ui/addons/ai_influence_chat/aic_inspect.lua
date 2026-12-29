-- aic_inspect.lua - #896 SPEC-896 INSPECTIONS AND SMUGGLING (N6), slices S0-S1 of the final design (Notion 4064618ed15b8192ac25c4a87d85ae14).
--
-- A patrol finds contraband on the ship the commander flies and he chooses "Talk to the officer" (md/conversations.xml): the chat opens
-- with the inspecting pilot in the police role. THE OFFICER DECIDES (house law): he is given the stop as facts - what is aboard by his
-- law, how hard the hold was to read, whether his service takes bribes, what the commander has tried this stop - and chooses from a
-- closed menu: confiscate (jettisoned on his order), look_away (jettisoned, the crates left where they float), by_the_book (no deal:
-- vanilla's two minutes run) or seize (call it in: vanilla's trouble). Code gives facts, validates and executes, and never clamps:
-- a ruling off the menu is refused and the officer is asked once more, verdict only; a model that cannot answer leaves the stop to
-- vanilla, never a computed verdict in his voice. THE DICE ARE THE BACKSTOP: the latest attempt this stop (persuade, deceive, bribe,
-- threaten - floor-rolled under this block) decides what he may choose; a caught lie shuts the look-away for the stop; a botched
-- bribe or threat, a CATASTROPHIC roll or a defied final ruling are the only grounds to call it in. MD (md/aic_inspect.xml) owns the
-- stop's lifecycle and carries out the ruling through vanilla's own branches; this file never ends the conversation through conv_end.
-- NO MONEY MOVES IN S1: fines and bribes wait for Ken's ruling on the #33 freeze (R-N6-9); a release with the cargo aboard waits for
-- the recon patch (R-N6-4). Every loss is announced (the confiscation comm, the called-in comm). Own crew never inspect: a stop's
-- police are always foreign. Its own file: aic_uix.lua is past the editor limit (one-line hooks only).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][INSPECT] " .. tostring(m)) end end

-- SETTINGS (aic_tune.lua, ECONOMIC > INSPECTIONS): each is read where it is used. The talk switch itself is MD's (Toggles.$insp,
-- read by the conversations.xml diff). PATIENCE: the commander's lines an officer hears before he rules | LOOKAWAY: an officer may
-- look away | SEIZE: an officer may call it in (on grounds only)
A.INSPECT = { PATIENCE = 3, LOOKAWAY = true, SEIZE = true }
-- fixed terms of the design (S1)
-- (no walk-out cap: after grounds or on a final ruling every ESC is a walk-out the officer rules on - only his 30 s silence lets
-- the stop go to vanilla, and that is announced; #896 review L2)
A.INSPECT_K = { RULING_S = 30, BRACKET_S = 3, TRIES = 2, SAY_WORDS = 20, MERIT_MIN = -40, MERIT_MAX = 10, BIG = 1000000,
                HIST = 20, ENDHOLD_S = 5,
                MONEY = false,     -- S2: no fine, no bribe until Ken rules R-N6-9 (the #33 freeze)
                RELEASE = false }  -- S3: no release with the cargo aboard until R-N6-4 (the order.move.recon patch)
local K = A.INSPECT_K
local TOKEN = "aic_inspect"
A.INSPECT_V = 1
A._insp = A._insp or { hist = {}, rec = {} }

local function now()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    if ok and tonumber(t) then return tonumber(t) end
    return (A.GameSeconds and A.GameSeconds()) or 0
end
local function credits(n)
    n = math.floor(tonumber(n) or 0)
    local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. s .. " Cr"
end

-- ---------------------------------------------------------------- the store (#781 guarded): the last stops and what each faction holds
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.hist, c.rec = A.INSPECT_V, A._insp.hist, A._insp.rec
    A.StoreCard(TOKEN, c)
end
-- pure: a stored card merged into the live store (live stops recorded before the read landed are kept, after the stored ones)
function A.InspectMerge(S, card)
    if type(card) ~= "table" then return S end
    local mine, seen = S.hist or {}, {}
    S.hist = {}
    for _, h in ipairs(type(card.hist) == "table" and card.hist or {}) do if type(h) == "table" then S.hist[#S.hist + 1] = h; seen[tostring(h.id) .. "@" .. tostring(h.t)] = true end end
    for _, h in ipairs(mine) do if not seen[tostring(h.id) .. "@" .. tostring(h.t)] then S.hist[#S.hist + 1] = h end end
    while #S.hist > K.HIST do table.remove(S.hist, 1) end
    S.rec = S.rec or {}
    for f, r in pairs(type(card.rec) == "table" and card.rec or {}) do
        local m = S.rec[f]
        if m == nil then S.rec[f] = r
        elseif type(r) == "table" then for k, n in pairs(r) do if tonumber(n) then m[k] = math.max(tonumber(m[k]) or 0, tonumber(n)) end end end
    end
    return S
end
function A.InspectHydrate()
    if A._inspHydrated or not A.LoadCard then return end
    A._inspHydrated = true
    A.LoadCard(TOKEN, function(card) A.InspectMerge(A._insp, card); log("stops restored: " .. #A._insp.hist .. " on record") end)
end

-- ---------------------------------------------------------------- the live stop (not saved: a load closes the talk, MD lapses it)
local function live() local I = A._inspNow; return (type(I) == "table" and not I.over) and I or nil end
function A.InspectLive() return live() ~= nil end
local function seedOf(ctx) return tostring((type(ctx) == "table" and (ctx.seed or ctx.npc_seed)) or "") end
-- is this correspondent the officer of the live stop? (the seed MD sent; the name only when no seed is known)
function A.InspectIsOfficer(ctx)
    local I = live()
    if not I or type(ctx) ~= "table" then return false end
    local s = seedOf(ctx)
    if s ~= "" and tostring(I.seed or "") ~= "" then return s == tostring(I.seed) end
    return tostring(ctx.target or "") == tostring(I.officer or "")
end
-- the inspection owns this reply: no other lane (shakedown, security alert, hire, supply, assoc, broker, loan, transfer) acts on it
function A.InspectOwnsReply(ctx)
    return live() ~= nil and type(ctx) == "table" and (A.InspectIsOfficer(ctx) or tostring(ctx.role or ctx.npc_role or "") == "police")
end
A.InspectOwnsMoney = A.InspectOwnsReply
-- is this surface the officer's own (the chat showing him, or the 1c channel / a hand-off surface over that chat)? Every close hook
-- asks this first: another correspondent's chat closes as it always has, even while a stop waits on vanilla (#896 review E1)
local function chatNow() return rawget(_G, "X4_Terminal_Menu") end
local function surfaceCtx(m)
    if type(m) == "table" and type(m.currentContext) == "table" then return m.currentContext end
    local tm = chatNow()
    return (type(tm) == "table" and type(tm.currentContext) == "table") and tm.currentContext or nil
end
function A.InspectOwnsSurface(m)
    return live() ~= nil and A.InspectIsOfficer(surfaceCtx(m))
end
function A.InspectView()
    return { lookaway = A.INSPECT.LOOKAWAY ~= false, seize = A.INSPECT.SEIZE ~= false, patience = tonumber(A.INSPECT.PATIENCE) or 3, ring = false }
end

-- MD -> Lua: the FIRST value of a key wins (MD sends its own fields first and free text - names, wares - last)
local function q(param)
    local t = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do if t[k] == nil then t[k] = v end end
    return t
end
A.InspectParam = q

-- "Spaceweed x300 ~49800; Maja Dust x40 ~..." -> "300 Spaceweed (~49,800 Cr), 40 Maja Dust (~... Cr)"
function A.InspectWares(txt, novalue)
    local out = {}
    for part in (tostring(txt or "") .. ";"):gmatch("([^;]*);") do
        local name, n, v = part:match("^%s*(.-)%s+x(%d+)%s*~?(%d*)%s*$")
        if name and name ~= "" then
            out[#out + 1] = n .. " " .. name .. ((not novalue and v ~= "") and (" (~" .. credits(v) .. ")") or "")
        end
    end
    return table.concat(out, ", ")
end

-- ---------------------------------------------------------------- pure: the closed menu (3.1) - what the dice and the rules allow now
-- in-world meanings, as the officer reads them (linted by the gate: no system words, no ranking)
A.INSPECT_MEANING = {
    look_away = "have his cargo jettisoned and leave the crates where they float",
    confiscate = "have his contraband jettisoned; your patrol deals with the crates",
    by_the_book = "no deal: he jettisons it himself within two minutes, or your patrol moves in",
    seize = "call it in now: your patrol moves on his ship",
}
local MEANING = A.INSPECT_MEANING
local ORDER = { "look_away", "confiscate", "by_the_book", "seize" }
local function landed(t) return t == "SUCCESS" or t == "EXCEPTIONAL" end
-- the attempts that can talk an officer round (3.1). A landed bribe unlocks nothing until a take exists (S2); a landed poach is no
-- plea at a stop - an officer turned informant is S7, out of scope (#896 review L4)
local TALKS_ROUND = { persuade = true, deceive = true, threaten = true }
A.INSPECT_TALKS_ROUND = TALKS_ROUND
-- st: { tier, ti (latest attempt's tier and intent), attempted, lied, grounds, lines, conceded, final }; view: InspectView()
-- -> allowed { verdict, ... } in menu order, early (bool), why early ("turn 1" | "early")
function A.InspectAllowed(st, view)
    st, view = st or {}, view or {}
    local ok = { confiscate = true, by_the_book = true }
    -- release-class (S1: look_away only): his latest attempt talked the officer round; a caught lie shuts it for the stop
    if landed(st.tier) and TALKS_ROUND[st.ti] and not st.lied and view.lookaway ~= false then ok.look_away = true end
    if st.grounds and view.seize ~= false and not view.ring then ok.seize = true end
    local lines = tonumber(st.lines) or 0
    local early, why = false, nil
    if not st.final then
        if lines <= 1 then early, why = true, "turn 1"
        elseif lines < (tonumber(view.patience) or 3) and not st.attempted and not st.conceded then early, why = true, "early" end
    end
    local out = {}
    -- a seize on grounds is never early
    for _, v in ipairs(ORDER) do if ok[v] and (not early or v == "seize") then out[#out + 1] = v end end
    return out, early, why
end
local KNOWN = { release = true, fine_release = true, look_away = true, confiscate = true, fine_confiscate = true, by_the_book = true, seize = true }
local function band(x)
    local s = tostring(x == nil and "" or x):lower():gsub("^%s+", ""):gsub("%s+$", "")
    return (s == "" or s == "null") and "none" or s
end
A.InspectBand = band
local function echo(v) return (tostring(v):gsub("[%c%[%]|\"]", " "):sub(1, 40)) end
-- pure: his ruling against the menu. -> ok, why (in-world, for his sergeant's refusal), code. Refuses; never clamps.
function A.InspectValidate(ins, st, view)
    if type(ins) ~= "table" then return false, "no ruling", "none" end
    st, view = st or {}, view or {}
    local v = band(ins.verdict)
    if v == "none" then return false, "no ruling", "none" end
    if not KNOWN[v] then return false, "\"" .. echo(v) .. "\" is not a ruling you can give", "unknown" end
    if band(ins.pass) ~= "none" then return false, "a pass is not yours to give at this stop", "pass" end
    if band(ins.fine) ~= "none" or band(ins.take) ~= "none" or v == "fine_release" or v == "fine_confiscate" then
        if not K.MONEY then return false, "no money changes hands at this stop", "money" end
    end
    if (v == "release" or v == "fine_release") and not K.RELEASE then
        return false, "the cargo does not stay aboard - it is jettisoned, or he jettisons it himself", "release"
    end
    local allowed, early, ewhy = A.InspectAllowed(st, view)
    for _, a in ipairs(allowed) do if a == v then return true, nil, v end end
    if early then
        return false, (ewhy == "turn 1") and "hear him out first - he has said one line" or "hear him out first - he has neither made his case nor given in", ewhy
    end
    if v == "look_away" then
        if view.lookaway == false then return false, "your service does not look away", "setting" end
        if st.lied then return false, "he lied to you and you saw it - no look-away for him now", "lie" end
        if st.ti == "bribe" and landed(st.tier) then return false, "no money changes hands at this stop", "money" end
        return false, "he has not talked you round", "dice"
    end
    if v == "seize" then
        if view.ring then return false, "you cannot call it in from here", "ring" end
        if view.seize == false then return false, "your service does not call a ship in over this", "setting" end
        return false, "you have no grounds to call it in", "grounds"
    end
    return false, "that ruling is not open to you", "dice"
end

-- pure: a concession - the commander gives in (no attempt; the officer may rule at once after his first line)
local CONCEDE = { "take it", "what do i owe", "i'll pay", "i will pay", "dump it", "you win", "i give up", "i comply", "i'll comply",
    "it's yours", "its yours", "i'll drop it", "i will drop it", "i'll jettison", "i will jettison", "jettison it", "fair enough",
    "go ahead and take", "confiscate it", "do what you have to", "do what you must", "i'll dump", "i will dump", "have it your way" }
function A.InspectConcedes(said)
    local s = " " .. tostring(said or ""):lower():gsub("\226\128\153", "'"):gsub("%s+", " ") .. " "
    for _, c in ipairs(CONCEDE) do
        local i = s:find(c, 1, true)
        if i then
            -- a refusal is not a concession: a negation earlier in the same sentence ("I won't let you take it")
            local before = s:sub(1, i - 1):match("([^%.!%?;]*)$") or ""
            if not (before:find("n't ", 1, true) or before:find(" not ", 1, true) or before:find(" never ", 1, true) or before:find(" no ", 1, true)) then return c end
        end
    end
    if s:match("^%s*fine[%s%.!,]") or s:match("^%s*okay,? okay[%s%.!,]") then return "fine" end
    return nil
end

-- pure: player text lint (system words, brackets, length) -> the line, or nil (then only the bracket shows)
local SYSWORDS = { "model", "llm", "deterministic", "engine", "slice", "json", "prompt", "vanilla" }
A.INSPECT_SYSWORDS = SYSWORDS
function A.InspectLint(s, maxWords)
    s = tostring(s or ""):gsub("%c", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("^\"(.*)\"$", "%1")
    if s == "" or s:find("[%[%]{}|<>]") then return nil end
    local low = " " .. s:lower() .. " "
    for _, w in ipairs(SYSWORDS) do if low:find("%f[%a]" .. w .. "%f[%A]") then return nil end end
    local n = 0
    for _ in s:gmatch("%S+") do n = n + 1 end
    if n > (maxWords or K.SAY_WORDS) then return nil end
    return s
end

-- ---------------------------------------------------------------- telling the commander
local function menuNow()
    local cm = rawget(_G, "AIC_Comm_Menu")
    if cm and cm.active then return cm end
    return rawget(_G, "X4_Terminal_Menu")
end
local function line(text, err)
    local tm = chatNow()
    if tm and tm.active then
        tm.history = tm.history or {}
        table.insert(tm.history, { role = "assistant", err = err and true or nil, text = text })
        if tm.display then pcall(tm.display) end
    end
end
-- a bracket is said on the next poll, so it lands under the officer's reply (OnReply runs before the reply is appended)
local function say(text) A._inspSay = A._inspSay or {}; A._inspSay[#A._inspSay + 1] = text end
function A.InspectSayFlush() local qq = A._inspSay; A._inspSay = nil; for _, t in ipairs(qq or {}) do line(t, true) end end
local function notify(msg)
    log("TOLD: " .. tostring(msg))
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end)
end
local function comm(title, sender, body)
    log("COMM " .. tostring(title) .. " from " .. tostring(sender) .. ": " .. tostring(body):gsub("%s+", " "):sub(1, 200))
    -- CLAUDE VOICE-ALL V8 (AGENT-WAYS): the one who reports it speaks; the plain line otherwise
    if A.VoiceFrom and A.VoiceFrom({ name = tostring(sender), role = "who reports to the commander about the inspection" }, title, body, "high", "",
        "You are telling the commander how an inspection of their ship went.", tostring(sender), "personnel") then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, sender = tostring(sender), priority = "high", cmdid = "", body = body }) end)
end
local function remember(tok, text, w)
    if not (A.WithCard and A.AddCardFact) or tostring(tok or "") == "" then return end
    pcall(A.WithCard, tok, function(card) A.AddCardFact(card, text, "game_observed", w or 12, "relationship") end)
end
local function md(control, p) pcall(function() AddUITriggeredEvent("ai_influence", control, p) end) end
local function quote(s) return (tostring(s or ""):gsub("%c", " "):gsub("\"", "'"):gsub("%s+", " "):sub(1, 120)) end

-- ---------------------------------------------------------------- MD -> Lua: the stop opens (Talk)
function A.InspectOnOpen(param)
    local p = q(param)
    if tostring(p.id or "") == "" then return end
    local I = A._inspNow
    if not (type(I) == "table" and I.id == p.id and not I.over) then
        I = { id = p.id, att = {}, seq = {}, lines = 0, t0 = now() }
        A._inspNow = I
    end
    I.seed, I.pf, I.officer, I.fname = tostring(p.seed or ""), tostring(p.pf or ""), tostring(p.officer or "the officer"), tostring(p.fname or "the patrol")
    I.pship, I.pcode, I.ship, I.sector = tostring(p.pship or ""), tostring(p.pcode or ""), tostring(p.ship or "your ship"), tostring(p.sector or "")
    I.value, I.onlycargo, I.hide, I.incorr = tonumber(p.value) or 0, tostring(p.onlycargo) == "1", tonumber(p.hide) or 0, tostring(p.incorr) == "1"
    I.nC, I.nI, I.kC, I.kI, I.stand = tonumber(p.nC) or 0, tonumber(p.nI) or 0, tonumber(p.kC) or 0, tonumber(p.kI) or 0, tonumber(p.stand) or 0
    I.wn, I.cargo, I.inv = tostring(p.wn or "contraband"), tostring(p.cargo or ""), tostring(p.inv or "")
    -- MD keeps the stop's grounds: a talk reopened after a UI reload still knows the botched bribe (#896 review E11/L11)
    if not I.grounds and tostring(p.grounds or "") ~= "" then I.grounds = tostring(p.grounds); log("grounds " .. I.id .. " " .. I.grounds .. " (kept by MD)") end
    I.closing, I.endHold, I.convOver = nil, nil, nil
    local menu = A.InspectAllowed({ lines = 99, attempted = true }, A.InspectView())
    log("facts " .. I.id .. " value " .. I.value .. " allowed=" .. table.concat(menu, ",") .. " | " .. I.officer .. " (" .. I.fname .. ") cargo ["
        .. I.cargo .. "] inv [" .. I.inv .. "] onlycargo " .. (I.onlycargo and 1 or 0) .. " hide " .. I.hide .. " incorr " .. (I.incorr and 1 or 0))
end

-- ---------------------------------------------------------------- D: the officer's prompt block (only while a stop is live and he is the speaker)
local function lost(I)
    local c, i = A.InspectWares(I.cargo), A.InspectWares(I.inv)
    if c ~= "" and i ~= "" then return c .. ", and in his own pockets " .. i end
    return (c ~= "") and c or i
end
local function copyState(I, extra)
    local st = { tier = I.tier, ti = I.ti, attempted = I.attempted, lied = I.lied, grounds = I.grounds, lines = I.lines, conceded = I.conceded }
    for k, v in pairs(extra or {}) do st[k] = v end
    return st
end
function A.InspectPromptBlock(ctx, said, token, dnd)
    local I = live()
    if not I or not A.InspectIsOfficer(ctx) then return "" end
    if I.lastLine ~= said then
        I.lines = (tonumber(I.lines) or 0) + 1
        I.lastLine = said
        if A.InspectConcedes(said) then I.conceded = true end
    end
    I.token = tostring(token or I.token or "")
    local view = A.InspectView()
    local opts, ids = {}, {}
    -- a FINAL ruling on the table is his word: he is not asked to rule again; only CONFIRM or a refusal settles it (#896 review L3)
    local stands = (type(I.pending) == "table" and I.pending.final and not I.pending.auto) and I.pending.v or nil
    local base = stands and {} or A.InspectAllowed(copyState(I), view)
    local have = {}
    for _, v in ipairs(base) do have[v] = "" end
    -- what THIS line could open: the dice have already decided how each attempt it could be lands (the DICE CHECK RULES block)
    local att = type(ctx) == "table" and ctx._att or nil
    if not stands and type(dnd) == "table" and type(dnd.outcomes) == "table" and type(att) == "table" and not att.non and type(att.show) == "table" then
        for _, id in ipairs({ "persuade", "deceive", "threaten", "bribe" }) do
            local o = dnd.outcomes[id]
            if att.show[id] and type(o) == "table" and o.tier then
                local ex = { tier = o.tier, ti = id, attempted = true }
                if id == "deceive" and (o.tier == "FAIL" or o.tier == "CATASTROPHIC") then ex.lied = true end
                if o.tier == "CATASTROPHIC" or ((id == "bribe" or id == "threaten") and o.tier == "FAIL") then ex.grounds = I.grounds or id end
                for _, v in ipairs((A.InspectAllowed(copyState(I, ex), view))) do
                    if have[v] == nil then
                        have[v] = (v == "seize") and " (only if his latest line was a bribe or threat and it failed)"
                            or ((v == "look_away") and " (only if his latest line talked you round)" or " (once he has made his case)")
                    end
                end
            end
        end
    end
    for _, v in ipairs(ORDER) do if have[v] then opts[#opts + 1] = v .. " - " .. MEANING[v] .. have[v]; ids[#ids + 1] = v end end
    local fix = I.fix
    I.fix = nil
    log("line " .. I.id .. " " .. I.lines .. "/" .. view.patience .. " choices=" .. table.concat(ids, ",") .. (I.conceded and " (conceded)" or "")
        .. (I.tier and (" latest " .. tostring(I.ti) .. " " .. tostring(I.tier)) or ""))
    local wares = lost(I)
    return " INSPECTION - you are the " .. I.fname .. " police officer who stopped this ship; it is your call. Ship " .. I.ship
        .. ", flown by the commander himself, in " .. ((I.sector ~= "") and I.sector or "your space") .. " (" .. I.fname .. " law). Contraband aboard by your law: "
        .. ((wares ~= "") and wares or "none listed") .. "."
        .. ((I.hide > 0) and " His hold was hard to read." or "")
        .. (I.incorr and " Your service does not take bribes." or "")
        .. (I.lied and (" He tried to deceive you and you saw through it: \"" .. I.lied .. "\".") or "")
        .. " You have heard " .. I.lines .. " of his " .. view.patience .. " lines. Do not rule before he has made his case or given in."
        .. (stands and (" YOUR RULING STANDS: " .. stands .. " - " .. tostring(MEANING[stands]) .. ". He complies or refuses it; do not rule again.")
            or ((#opts > 0) and (" YOUR CHOICES NOW: " .. table.concat(opts, "; ") .. ".") or " YOUR CHOICES NOW: none yet - hear him out."))
        .. (have.look_away and " A look-away clears him with your patrol here for an hour." or "")
        .. " You may only look away if he has talked you round; you may only call it in if a bribe or threat of his failed, or he defied your ruling."
        .. " No money changes hands at this stop - never use \"transfer\"."
        .. ((#ids > 0) and (" When you rule, add \"inspect\":{\"verdict\":\"<" .. table.concat(ids, "|") .. ">\",\"why\":\"<one short sentence from these facts>\"};"
            .. " while you are still talking, leave it out.") or "")
        .. (fix and (" YOUR SERGEANT REFUSED YOUR LAST RULING: " .. fix .. ".") or "")
end

-- ---------------------------------------------------------------- the dice: merit (H3) and the floor roll (F1)
-- the merit of THIS attempt at the stop, from facts only, bounded [-40, +10]; 0 unless a stop is live and he is the speaker
function A.InspectMeritBonus(intent, ctx)
    local I = live()
    if not I or not A.InspectIsOfficer(ctx) then return 0 end
    local terms, sum = {}, 0
    local cross = 0
    for id, n in pairs(I.att or {}) do if id ~= intent then cross = cross + (tonumber(n) or 0) end end
    if cross > 0 then local c = math.max(-30, -10 * cross); sum = sum + c; terms[#terms + 1] = "other attempts this stop " .. c end
    if intent == "bribe" and I.incorr then sum = sum - 20; terms[#terms + 1] = "his service does not take bribes -20" end
    if intent == "deceive" and (tonumber(I.hide) or 0) > 0 then sum = sum + 5; terms[#terms + 1] = "a hold hard to read +5" end
    if intent == "persuade" and (tonumber(I.nC) or 0) == 0 and (tonumber(I.nI) or 0) > 0 then sum = sum + 5; terms[#terms + 1] = "nothing in the hold +5" end
    if (tonumber(I.value) or 0) > K.BIG then sum = sum - 10; terms[#terms + 1] = "over 1,000,000 Cr of contraband -10" end
    sum = math.max(K.MERIT_MIN, math.min(K.MERIT_MAX, sum))
    if #terms > 0 then log("merit " .. tostring(intent) .. " " .. string.format("%+d", sum) .. " (" .. table.concat(terms, "; ") .. ")") end
    return sum
end
-- pure: a COVER STORY at a stop - words that disown the find, contest the scan or name a false paper trail. Only these (or the house
-- denial cue) make the floor roll a deceive: an admission, a plea, a thanks or a bare "it's legal" is never rolled as a lie by code
-- (#896 review L1/E4: show.deceive is any stated fact for a foreign officer; the model may still declare a deceive on its own)
local COVER = { "not mine", "isn't mine", "is not mine", "aren't mine", "are not mine", "not my cargo", "not my crates", "not ours",
    "planted", "someone else's", "somebody else's", "manifest", "licence", "license", "permit", "papers", "paperwork",
    "false reading", "false positive", "misread", "medical stock", "medical supplies", "medical shipment", "for the clinic",
    "for a clinic", "for the hospital", "for a hospital" }
local SCAN_WORD, SCAN_BAD = { "scan", "scanner", "scanners", "sensor", "sensors" },
    { "wrong", "glitch", "glitched", "glitching", "broken", "faulty", "malfunction", "malfunctioning", "error", "mistaken" }
function A.InspectCoverStory(text)
    local s = " " .. tostring(text or ""):lower():gsub("\226\128\153", "'"):gsub("[^%w']+", " ") .. " "
    for _, c in ipairs(COVER) do if s:find(" " .. c .. " ", 1, true) then return c end end
    for _, w in ipairs(SCAN_WORD) do
        if s:find(" " .. w .. " ", 1, true) then
            for _, b in ipairs(SCAN_BAD) do if s:find(" " .. b .. " ", 1, true) then return w .. " " .. b end end
        end
    end
    return nil
end
-- under the inspection block a plea or a story is rolled even when the model declared nothing (the #892 loan-floor pattern; the bribe
-- and threaten floors already exist) - only on a CUE in this line (4.5). A plain concession is not an attempt.
function A.InspectFloorIntent(att)
    local I = live()
    if not I or type(att) ~= "table" or att.non or type(att.show) ~= "table" then return nil end
    if I.lastLine ~= att.text then return nil end
    if A.InspectConcedes(att.text) then return nil end
    local cues = type(att.cues) == "table" and att.cues or {}
    if att.show.persuade and cues.persuade then return "persuade", "inspection" end
    if att.show.deceive and (cues.deceive or A.InspectCoverStory(att.text)) then return "deceive", "inspection" end
    return nil
end

-- ---------------------------------------------------------------- the officer's reply (H2, above LoanOnReply: it clears _dndLast)
local function grounds(I, cause, said)
    if I.grounds then return end
    I.grounds = cause
    md("aic_inspect_grounds", { id = I.id, cause = cause })
end
function A.InspectAttempt(I, ci, tier, said, token)
    ci, tier = tostring(ci or ""), tostring(tier or "")
    if ci == "" or tier == "" then return end
    I.att[ci] = (I.att[ci] or 0) + 1
    I.seq[#I.seq + 1] = ci
    I.tier, I.ti, I.attempted = tier, ci, true
    if ci == "threaten" and landed(tier) then I.threatened = true end
    if ci == "deceive" and (tier == "FAIL" or tier == "CATASTROPHIC") then
        I.lied = quote(said)
        log("caught lie " .. I.id .. ": \"" .. I.lied .. "\"")
    end
    if tier == "CATASTROPHIC" or ((ci == "bribe" or ci == "threaten") and tier == "FAIL") then
        if not I.grounds then log("grounds " .. I.id .. " " .. ci .. " " .. tier) end
        grounds(I, ci, said)
    end
    -- whatever the close path, a failed attempt is on the officer's card at once
    if tier == "FAIL" or tier == "CATASTROPHIC" then
        remember(token or I.token, "[inspection] At a stop in " .. tostring(I.sector) .. " the commander tried to " .. ci .. " me over his "
            .. tostring(I.wn) .. ", and it failed: \"" .. quote(said) .. "\"", 14)
    end
end
local function setPending(p)
    local tm = chatNow()
    if not tm then return false end
    tm._pendingAction = p
    return true
end
local function clearPending()
    local tm = chatNow()
    if tm and type(tm._pendingAction) == "table" and tm._pendingAction.insp then tm._pendingAction = nil end
end
-- a valid ruling: seize and by_the_book close after a 3 s bracket (a held seize ALWAYS closes notcomply); the others wait for CONFIRM
function A.InspectHold(I, v, ins, final)
    I.v0, I.finalHeld = v, final and true or false
    if v == "seize" or v == "by_the_book" then
        clearPending()
        I.pending = { v = v, auto = true, t = now(), final = final }
        if v == "seize" then say("[He calls it in.]")
        else say("[Jettison your " .. I.wn .. " within two minutes, or " .. I.fname .. " police move in.]") end
        log("ruling " .. v .. " " .. I.id .. " - closing in " .. K.BRACKET_S .. " s")
        return
    end
    I.pending = { v = v, t = now(), final = final, why = tostring(type(ins) == "table" and ins.why or ""):sub(1, 160) }
    setPending({ control = "aic_inspect_settle", insp = 1, id = I.id, v = v, final = final and 1 or 0, tx = I.id .. "-" .. v })
    log("held " .. v .. " " .. I.id .. (final and " (final)" or " (proposal)"))
end
function A.InspectOnReply(obj, ctx, said, token, raw)
    local I = live()
    if not I or type(ctx) ~= "table" or ctx.courier or not A.InspectIsOfficer(ctx) then return end
    if I.lastLine ~= said then return end
    I.token = tostring(token or I.token or "")
    local dl = A._dndLast
    if type(dl) == "table" and dl.text == said and dl.tier then A.InspectAttempt(I, dl.ci, dl.tier, said, token) end
    local ins = (type(obj) == "table" and type(obj.inspect) == "table") and obj.inspect or nil
    if I.ruling then
        if ins and band(ins.verdict) ~= "none" then log("verdict in talk ignored - a ruling call is out " .. I.id) end
        return
    end
    if I.closing or (I.pending and I.pending.auto) then return end
    -- a FINAL ruling stands: talk after it moves nothing (only CONFIRM or a refusal settles it) (#896 review L3, E7)
    if I.pending and I.pending.final then
        if ins and band(ins.verdict) ~= "none" then log("verdict in talk ignored - his final ruling stands " .. I.id .. " (" .. tostring(I.pending.v) .. ")") end
        return
    end
    local view = A.InspectView()
    -- his patience: once he has heard PATIENCE lines the talk is over - whatever is held then is final (3.5/3.6)
    local atCap = (tonumber(I.lines) or 0) >= view.patience
    if ins and band(ins.verdict) ~= "none" then
        local v = band(ins.verdict)
        local ok, why, code = A.InspectValidate(ins, copyState(I), view)
        if ok then
            log("verdict " .. v .. " " .. I.id .. " (latest " .. tostring(I.tier and (I.ti .. " " .. I.tier) or "none") .. (I.conceded and ", conceded" or "") .. ") VALID")
            A.InspectHold(I, v, ins, atCap)   -- a ruling in talk is a proposal; held once his patience is spent it is final (3.6)
            return
        end
        log("verdict " .. v .. " " .. I.id .. " REFUSED (" .. tostring(code) .. "): " .. tostring(why))
        if code == "turn 1" or code == "early" then
            I.fix = why
            say("[He thinks better of it.]")   -- his line stays on screen; the commander is told it settled nothing (#896 review L6)
            return
        end
        say("[He checks with his sergeant.]")
        A.InspectAskRuling(I, "refused", why)
        return
    end
    if not atCap then return end
    if I.pending then
        -- a proposal still on the table when his patience runs out: it is his ruling now, final (no reroll can move it - review L3/E3)
        I.pending.final, I.finalHeld = true, true
        setPending({ control = "aic_inspect_settle", insp = 1, id = I.id, v = I.pending.v, final = 1, tx = I.id .. "-" .. tostring(I.pending.v) })
        say("[He has heard enough - his ruling stands.]")
        log("held " .. tostring(I.pending.v) .. " " .. I.id .. " (final - patience)")
        return
    end
    A.InspectAskRuling(I, "patience")
end
-- H5: an officer at a stop proposed a transfer - refused, fed back, and (past the opening) asked once for his ruling
function A.InspectTransferRefused(ctx)
    local I = live()
    if not I then return end
    I.fix = "no money changes hands at this stop - you rule through \"inspect\""
    log("transfer refused " .. I.id .. " - money at a stop moves only through his ruling")
    local _, early = A.InspectAllowed(copyState(I), A.InspectView())
    if not early and not I.pending and not I.ruling then A.InspectAskRuling(I, "transfer", "no money changes hands at this stop") end
end

-- ---------------------------------------------------------------- the ruling call (3.4 re-ask, 3.5 patience, 3.6 walk-out / defiance)
-- pure: the verdict-only prompt
function A.InspectRulingPrompt(I, allowed, why)
    local opts = {}
    for _, v in ipairs(allowed) do opts[#opts + 1] = v .. " - " .. MEANING[v] end
    local facts = {}
    if I.lied then facts[#facts + 1] = "He tried to deceive you and you saw through it." end
    if I.grounds == "bribe" then facts[#facts + 1] = "He offered you a bribe, and it failed." end
    if I.grounds == "threaten" then facts[#facts + 1] = "He threatened you, and it failed." end
    if I.grounds == "defy" then facts[#facts + 1] = "He refused your ruling." end
    if I.walkouts and I.walkouts > 0 then facts[#facts + 1] = "He tried to walk away from you." end
    if landed(I.tier) and TALKS_ROUND[I.ti] and not I.lied then facts[#facts + 1] = "He talked you round." end
    local wares = lost(I)
    return "VERDICT ONLY. You are " .. tostring(I.officer) .. ", " .. tostring(I.fname) .. " police. You stopped the commander's ship " .. tostring(I.ship)
        .. ((I.sector ~= "") and (" in " .. I.sector) or "") .. " with " .. ((wares ~= "") and wares or "contraband") .. " aboard, illegal by your law."
        .. ((#facts > 0) and (" " .. table.concat(facts, " ")) or "")
        .. ((why and why ~= "") and (" Your sergeant will not sign that: " .. why .. ".") or "")
        .. " Choose ONE: " .. table.concat(opts, "; ") .. "."
        .. " Reply ONLY {\"inspect\":{\"verdict\":\"<" .. table.concat(allowed, "|") .. ">\",\"why\":\"<one short sentence>\",\"say\":\"<what you tell him, "
        .. K.SAY_WORDS .. " words or fewer>\"}}"
end
local INSPECT_VERDICT_SYNONYMS = {
    ["look away"] = "look_away", ["look-away"] = "look_away",
    ["by the book"] = "by_the_book", ["by-the-book"] = "by_the_book",
    ["fine release"] = "fine_release", ["fine-release"] = "fine_release",
    ["fine confiscate"] = "fine_confiscate", ["fine-confiscate"] = "fine_confiscate",
    jettison = "confiscate",
    call_in = "seize", ["call in"] = "seize", ["call-in"] = "seize",
}
-- pure: his answer -> { verdict, why, say } or nil (a floor model may wrap or cut off JSON; CleanSayLine is NOT run
-- on say so A.InspectLint still rejects [brackets] and system words verbatim)
function A.InspectParseRuling(raw)
    local obj, cutOff
    if A.DecodeJsonLoose then obj, cutOff = A.DecodeJsonLoose(raw) end
    local rec
    if type(obj) == "table" then
        rec = (type(obj.inspect) == "table") and obj.inspect or obj
    end
    local function trimStr(s) return tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "") end
    local rawV, rawWhy, rawSay, rawFine, rawTake, rawPass
    if type(rec) == "table" and rec.verdict ~= nil then
        rawV = trimStr(rec.verdict)
        rawWhy = trimStr(rec.why)
        rawSay = trimStr(rec.say)
        rawFine = trimStr(rec.fine)
        rawTake = trimStr(rec.take)
        rawPass = trimStr(rec.pass)
    else
        local t = tostring(raw or "")
        local function f(k) return (t:match('"' .. k .. '"%s*:%s*"([^"]*)"') or ""):gsub("\\n", " "):gsub('\\"', '"'):gsub("^%s+", ""):gsub("%s+$", "") end
        rawV = f("verdict")
        rawWhy = f("why")
        rawSay = f("say")
        rawFine = f("fine")
        rawTake = f("take")
        rawPass = f("pass")
    end
    if rawV == "" then return nil end
    local v = (A.NormalizeChoice and A.NormalizeChoice(rawV, KNOWN, INSPECT_VERDICT_SYNONYMS)) or rawV:lower()
    if cutOff and rawSay ~= "" and not rawSay:find("[%.!%?\"']$") and not rawSay:find("%.%.%.$") then
        rawSay = rawSay:gsub("%s+%S*$", ""):gsub("[%s,;:%-]+$", "")
        if rawSay ~= "" then rawSay = rawSay .. "..." end
    end
    return { verdict = v, why = rawWhy:sub(1, 200), say = rawSay:sub(1, 300), fine = rawFine, take = rawTake, pass = rawPass }
end
local function rulingSend(I, why)
    local R = I.ruling
    R.tries = R.tries + 1
    local view = A.InspectView()
    local st = copyState(I, { final = true })
    if R.cause == "refused" or R.cause == "transfer" then st.final = (tonumber(I.lines) or 0) >= view.patience end
    local allowed = A.InspectAllowed(st, view)
    if #allowed == 0 then I.ruling = nil; log("ruling call " .. I.id .. " has no choice to offer - the talk goes on") return end
    local prompt = A.InspectRulingPrompt(I, allowed, why)
    log("ruling call " .. I.id .. " (" .. R.cause .. ") try " .. R.tries .. " choices=" .. table.concat(allowed, ","))
    local gen = R.gen
    A.SendDirect({ { role = "system", content = prompt } }, { max_tokens = 160, response_format = { type = "json_object" }, cat = "conv" }, function(ok, raw)
        local J = live()
        if not (J and J == I and I.ruling and I.ruling.gen == gen) then log("late ruling for " .. tostring(I.id) .. " dropped") return end
        local ins = ok and A.InspectParseRuling(raw) or nil
        local okv, why2, code = A.InspectValidate(ins, st, view)
        if okv then
            I.ruling = nil
            local v = band(ins.verdict)
            log("verdict " .. v .. " " .. I.id .. " (ruling call, " .. R.cause .. ") VALID")
            local s = A.InspectLint(ins.say)
            if s then line(s, false) elseif tostring(ins.say or "") ~= "" then log("ruling say dropped by the lint: " .. quote(ins.say)) end
            A.InspectHold(I, v, ins, st.final)
            return
        end
        log("ruling refused " .. I.id .. " try " .. R.tries .. " (" .. tostring(code) .. "): " .. tostring(why2) .. " | " .. quote(raw))
        local cap = (R.cause == "refused" or R.cause == "transfer") and 1 or K.TRIES
        if R.tries < cap then return rulingSend(I, why2) end
        I.ruling = nil
        if R.cause == "refused" or R.cause == "transfer" then
            I.fix = why2 or why
            log("verdict refused twice " .. I.id .. ": " .. tostring(I.fix))
            line("[He thinks better of it.]", true)   -- the refused ruling he spoke settles nothing (#896 review L6)
        else
            log("no ruling " .. I.id .. " -> vanilla")
            A.InspectClose(menuNow(), "cancel")   -- announced: vanilla's two minutes (#896 review L5)
        end
    end)
end
function A.InspectAskRuling(I, cause, why)
    if not I or I.ruling or I.closing then return end
    if not A.SendDirect then
        log("no ruling " .. I.id .. " -> vanilla (no conversation service)")
        if cause ~= "refused" and cause ~= "transfer" then A.InspectClose(menuNow(), "cancel") end
        return
    end
    I.gen = (tonumber(I.gen) or 0) + 1
    I.ruling = { t = now(), cause = cause, tries = 0, gen = I.gen }
    -- the bracket promises only what his menu can hold (#896 review L7: with "Officers may call it in" OFF he rules again instead)
    if cause == "walk-out" or cause == "defied" then say(A.InspectView().seize and "[He is calling it in...]" or "[He weighs his ruling...]") end
    rulingSend(I, why)
end

-- ---------------------------------------------------------------- the inline gate (pending.insp): rows and choices
local function loseText(I, v)
    local w = lost(I)
    if w == "" then w = "your " .. tostring(I.wn) end
    if v == "look_away" then return w .. ", left floating - yours to scoop" end
    return w
end
function A.InspectHubPending(p)
    local I = live()
    if type(p) ~= "table" or not p.insp or not I or tostring(p.id) ~= tostring(I.id) then return nil end
    local final = tonumber(p.final) == 1
    local what = (p.v == "look_away") and ("He looks away: your " .. I.wn .. " is jettisoned and left where it floats")
        or ("Your " .. I.wn .. " is jettisoned on his order")
    -- a refusal is promised only what his menu can hold: with "Officers may call it in" OFF he rules again (#896 review L7)
    local refuse = A.InspectView().seize and "refuse it and he calls it in" or "refuse it and he rules again"
    return { kind = "INSPECTION", tx = I.id, rows = {
        { label = "He orders", value = what },
        { label = "You lose", value = loseText(I, p.v), tone = "cost" },
        { label = "His ruling", value = final and ("final - " .. refuse) or "open - decline it and keep talking", tone = final and "gated" or "ok" } } }
end
function A.InspectChoices(p)
    if type(p) ~= "table" or not p.insp then return nil end
    local refuse = A.InspectView().seize and "Refuse - he calls it in" or "Refuse - he rules again"
    return { { label = "Confirm - comply", line = "yes" },
             { label = (tonumber(p.final) == 1) and refuse or "Decline - keep talking", line = "no" } }
end
-- DECLINE: on a proposal = keep talking (the "no" goes to him as a line); on a FINAL ruling = defiance: grounds, and the officer rules
-- again with seize on his menu. -> true when this consumed the line
function A.InspectDeclined(p)
    local I = live()
    if not I or type(p) ~= "table" or not p.insp then return false end
    I.pending = nil
    if tonumber(p.final) == 1 then
        I.defied = true
        if not I.grounds then log("grounds " .. I.id .. " defy final ruling") end
        grounds(I, "defy")
        log("defied final ruling " .. I.id)
        line("[You refuse his ruling.]", true)
        A.InspectAskRuling(I, "defied")
        return true
    end
    log("proposal declined " .. I.id .. " - the talk goes on")
    return false
end

-- ---------------------------------------------------------------- every way out (3.6): MD owns the stop; this never sends conv_end
local CAUSE = { bribe = "an offered bribe", threaten = "a threat", defy = "you refused his ruling", deceive = "a lie he saw through",
                persuade = "what you said to him", poach = "an offer to change sides" }
-- every loss the stop causes is announced. The "Called in" comm waits for vanilla's trouble (InspectOnOutcome): the commander is told
-- once it is real, never on the strength of a section change nobody has seen land (#896 review E2). A cancel that leaves vanilla's
-- two minutes running always says so - by the book, a walk-out on a proposal, his silence, no ruling (#896 review L5/E10).
-- why: settled (his ruling is being carried out - the drop comm says it) | overtaken | gone (MD's Overtake toast says it) | lost
local function announce(I, how, why)
    local v = I.pending and I.pending.v
    if how == "notcomply" then
        I.v = "seize"
    elseif how == "cancel" then
        if why == "settled" or why == "overtaken" or why == "gone" then return end
        if why == "lost" then
            notify(((I.pship ~= "") and I.pship or "The patrol ship") .. " is gone - the stop is over.")
            return
        end
        if v == "by_the_book" then I.v = "by_the_book" end
        notify("Jettison your " .. I.wn .. " within two minutes, or " .. I.fname .. " police move in.")
    end
end
-- how: cancel | menu | proceed | notcomply | quiet | esc; why: see announce. -> true when this surface is the live stop's officer
-- (the caller must not close on its own); false for any other surface, which closes as it always has (#896 review E1)
function A.InspectClose(m, how, why)
    local I = live()
    if not I then return false end
    if not A.InspectOwnsSurface(m) then return false end
    if I.closing then return true end
    if not (type(m) == "table" and m.active and m.frame) then return true end
    how = tostring(how or "esc")
    if how == "esc" then
        local pnd = I.pending
        if pnd and pnd.v == "seize" then how = "notcomply"
        elseif pnd and pnd.auto then how = "cancel"   -- by the book is already his ruling: the two minutes run
        elseif (pnd and pnd.final) or I.grounds then
            -- walking out after grounds or on a final ruling (defiance, 3.6): the chat stays and the officer rules, seize on his menu.
            -- No cap (#896 review L2): while his ruling is out the press is swallowed; only his 30 s silence hands the stop to vanilla
            if I.ruling then log("ESC " .. I.id .. " while his ruling is out - the chat stays") return true end
            if pnd and pnd.final and not I.grounds then
                I.defied = true
                log("grounds " .. I.id .. " walked out on a final ruling")
                grounds(I, "defy")
            end
            I.walkouts = (tonumber(I.walkouts) or 0) + 1
            log("walk-out " .. I.id .. " (" .. tostring(I.grounds) .. ") - the chat stays; ruling call")
            I.pending = nil
            clearPending()
            A.InspectAskRuling(I, "walk-out")
            return true
        else how = "cancel" end
    end
    I.closing = how
    -- MD first: Abort_watch tells this close from a wheel pick by it
    md("aic_inspect_close", { id = I.id, how = how })
    if Helper then
        if how == "cancel" and Helper.closeMenuAndCancel then pcall(Helper.closeMenuAndCancel, m)
        elseif how == "menu" and Helper.closeMenuForSection then pcall(Helper.closeMenuForSection, m, "g_interactionmenu", { "comply", "PlayerInfoMenu", { 0, 0, "inventory" } })
        elseif how == "proceed" and Helper.closeMenuForSection then pcall(Helper.closeMenuForSection, m, "g_interactionresult", "comply")
        elseif how == "notcomply" and Helper.closeMenuForSection then pcall(Helper.closeMenuForSection, m, "g_interactionresult", "notcomply")
        elseif Helper.closeMenu then pcall(Helper.closeMenu, m, nil, false, false) end
    end
    if type(m.cleanup) == "function" then pcall(m.cleanup) end
    clearPending()
    announce(I, how, why)   -- told once the chat is down (a toast, never a line in his voice)
    log("close " .. I.id .. " -> " .. how)
    return true
end
-- AIChat.close (H10) names no one: it is raised for EVERY conversation that finishes. On the officer's own surface it holds the chat
-- (true: the caller must not close it) until MD says the conversation that ended was his (AIChat.inspect_ended, filtered to his pilot);
-- then the overlay goes quietly - no result, no conv_end. Any other conversation ending leaves the talk alone (#896 review E5/E1).
function A.InspectConvEnded(m)
    local I = live()
    if not I or not A.InspectOwnsSurface(m) then return false end
    if I.closing then return true end
    if not I.convOver then
        I.endHold = now()
        log("a conversation ended - the officer's chat stays until it is known to be his " .. I.id)
        return true
    end
    I.closing, I.endHold = "ended", nil
    if type(m) == "table" and m.active and m.frame then
        if Helper and Helper.closeMenu then pcall(Helper.closeMenu, m, nil, false, false) end
        if type(m.cleanup) == "function" then pcall(m.cleanup) end
    end
    clearPending()
    log("close " .. I.id .. " -> quiet (his conversation ended)")
    return true
end

-- ---------------------------------------------------------------- MD -> Lua: what happened
function A.InspectOnDone(param)
    local p = q(param)
    local I = live()
    if not I or p.id ~= I.id then log("settle " .. tostring(p.id) .. " answered after the stop - nothing to do") return end
    if tostring(p.no or "") ~= "" then
        log("Settle " .. I.id .. " no=" .. p.no)
        I.pending = nil
        if p.no == "gone" then
            line("[He breaks off - called away.]", true)
            A.InspectClose(menuNow(), "cancel", "gone")
        end
        return
    end
    I.v = p.v
    local mode = (p.mode == "menu" or p.mode == "proceed") and p.mode or "cancel"
    A.InspectClose(menuNow(), mode, "settled")
end
function A.InspectOnDropped(param)
    local p = q(param)
    local wares = A.InspectWares(p.wares, true)
    if wares == "" then log("dropped " .. tostring(p.id) .. ": nothing - nothing to announce") return end
    -- the comm names the engine's own dropped list (MD's read-back), so it says what was taken even when it differs from the facts
    if tostring(p.defect or "") == "1" then log("DEFECT drop set " .. tostring(p.id) .. " - the comm names what was jettisoned: " .. wares) end
    local officer, fname = tostring(p.officer or "the officer"), tostring(p.fname or "the patrol")
    local body = "Jettisoned on my order from your " .. tostring(p.ship or "ship") .. ((tostring(p.sector or "") ~= "") and (" in " .. p.sector) or "")
        .. ": " .. wares .. ". Illegal in " .. fname .. " space."
        .. ((p.v == "look_away") and " The crates are left where they float." or "")
        .. " - " .. officer .. ", " .. fname .. " police"
    comm((p.v == "look_away") and "Contraband jettisoned" or "Contraband confiscated", officer, body)
    local I = live()
    if I and I.id == p.id then I.dropped = wares end
end
local function record(I, out)
    if type(I) ~= "table" then return end
    local S = A._insp
    S.hist[#S.hist + 1] = { id = I.id, t = (A.GameSeconds and A.GameSeconds()) or 0, fac = I.pf, officer = I.officer, verdict = I.v or I.v0 or "",
                            wares = I.cargo, inv = I.inv, value = I.value, outcome = out, grounds = I.grounds, lied = I.lied and true or nil,
                            attempts = table.concat(I.seq or {}, ","), threatened = I.threatened }
    while #S.hist > K.HIST do table.remove(S.hist, 1) end
    if tostring(I.pf or "") ~= "" then
        local r = S.rec[I.pf] or {}
        S.rec[I.pf] = r
        local key = ({ confiscate = "confiscated", look_away = "lookedaway", seize = "seized", by_the_book = "bythebook" })[I.v or I.v0 or ""]
        if key then r[key] = (tonumber(r[key]) or 0) + 1 end
        if I.grounds and I.grounds ~= "defy" then r.failed = (tonumber(r.failed) or 0) + 1 end
    end
    save()
end
-- vanilla's trouble after he called it in: told now that it is real (#896 review E2)
local function calledIn(officer, fname, cause)
    comm("Called in", officer, fname .. " police have orders to stop your ship. Your standing with the " .. fname
        .. " will suffer. Cause: " .. (CAUSE[tostring(cause or "")] or "what happened at the stop") .. ".")
end
function A.InspectOnOutcome(param)
    local p = q(param)
    local I = A._inspNow
    if type(I) ~= "table" or I.id ~= p.id then
        -- the talk never reached this UI (no Talk, or a reload): the outcome is still recorded
        log("outcome " .. tostring(p.out) .. " " .. tostring(p.id) .. " (no talk on record)")
        if p.out == "trouble" and p.how == "notcomply" then
            calledIn(tostring(p.fname or "Police"), tostring(p.fname or "Police"), p.grounds)
        elseif (p.v == "confiscate" or p.v == "look_away") and p.out == "trouble" then
            comm("Flagged", tostring(p.fname or "Police"), tostring(p.fname or "The") .. " police flagged your ship: " .. tostring(p.wn or "contraband")
                .. " still aboard after the stop. Your standing with the " .. tostring(p.fname or "patrol") .. " will suffer.")
        end
        return
    end
    if I.v == "seize" and p.how ~= "notcomply" then
        -- MD's notcomply check found the call-in never reached vanilla and cancelled (the two minutes, told): no "Called in"
        log("seize " .. I.id .. " never reached vanilla (close " .. tostring(p.how) .. ") - recorded by the book")
        I.v = "by_the_book"
    end
    log("outcome " .. tostring(p.out) .. " " .. I.id .. " after " .. tostring(p.after) .. "s verdict " .. tostring(I.v or I.v0 or "none"))
    if p.out == "trouble" and p.how == "notcomply" then
        calledIn(I.officer, I.fname, I.grounds or p.grounds)
    elseif p.out == "trouble" and (p.v == "confiscate" or p.v == "look_away") then
        comm("Flagged", I.officer, I.fname .. " police flagged your ship: " .. I.wn .. " still aboard after the stop. Your standing with the "
            .. I.fname .. " will suffer.")
    end
    local m = chatNow()
    local mine = A.InspectOwnsSurface(m)   -- only the officer's own chat is closed by his outcome (#896 review E1)
    I.over = true
    if mine and m.active and not I.closing and Helper and Helper.closeMenu then pcall(Helper.closeMenu, m, nil, false, false); if m.cleanup then pcall(m.cleanup) end end
    clearPending()
    record(I, p.out)
    A._inspNow = nil
end
function A.InspectOnAbort(param)
    local p = q(param)
    local I = live()
    if not I or I.id ~= p.id then return end
    I.pending = nil
    A.InspectClose(chatNow(), "quiet")
    log("wheel pick " .. I.id .. " - the chat closed quietly; the stop runs as it always has")
end
function A.InspectOnOvertaken(param)
    local p = q(param)
    local I = live()
    if not I or I.id ~= p.id then return end
    I.pending, I.ruling = nil, nil
    line("[He breaks off - called away.]", true)
    A.InspectClose(menuNow(), "cancel", "overtaken")   -- MD's Overtake toast tells him he is clear
end
function A.InspectOnLost(param)
    local p = q(param)
    local I = live()
    if not I or I.id ~= p.id then return end
    I.pending, I.ruling = nil, nil
    log("officer lost " .. I.id .. " - the pending ruling is dropped, nothing is carried out")
    A.InspectClose(menuNow(), "cancel", "lost")   -- announced: the patrol ship is gone (#896 review L5)
end
function A.InspectOnEnded(param)
    local p = q(param)
    local I = live()
    if not I or I.id ~= p.id then return end
    I.convOver = true
    I.ruling = nil
    if not I.closing then A.InspectConvEnded(chatNow()) end
    clearPending()
end
function A.InspectOnTtl(param)
    local p = q(param)
    local I = live()
    if not I or I.id ~= p.id then return end
    A.InspectClose(menuNow(), (I.pending and I.pending.v == "seize") and "notcomply" or "cancel")
end

-- ---------------------------------------------------------------- the poll (H6): brackets, the 3 s close of seize / by_the_book, the 30 s cap
function A.InspectTick()
    A.InspectSayFlush()
    local I = live()
    if not I or I.closing then return end
    local t = now()
    -- a conversation ended somewhere and MD never said it was his: it was someone else's - the talk goes on (H10)
    if I.endHold and t - I.endHold >= K.ENDHOLD_S then
        I.endHold = nil
        log("the conversation that ended was not his - the talk goes on " .. I.id)
    end
    local pnd = I.pending
    if pnd and pnd.auto and t - (tonumber(pnd.t) or t) >= K.BRACKET_S then
        A.InspectClose(menuNow(), (pnd.v == "seize") and "notcomply" or "cancel")
        return
    end
    if I.ruling and t - (tonumber(I.ruling.t) or t) >= K.RULING_S then
        local cause = I.ruling.cause
        I.ruling = nil
        if cause == "refused" or cause == "transfer" then
            log("ruling call " .. I.id .. " timed out - the talk goes on")
            line("[He thinks better of it.]", true)   -- the refused ruling he spoke settles nothing (#896 review L6)
            return
        end
        log("no ruling " .. I.id .. " -> vanilla (30 s)")
        A.InspectClose(menuNow(), "cancel")   -- announced: vanilla's two minutes (#896 review L5); nothing said in his voice
    end
end

-- DEV (test commands): sim inspect mode cancel|menu|proceed | sim inspect state
function A.InspectSim(arg)
    local m = tostring(arg or ""):match("^inspect%s+mode%s+(%a+)")
    if m then md("aic_inspect_mode", { mode = m }); return "[sim: inspection close mode -> " .. m .. " (MD logs AIC INSPECT close mode)]" end
    local I = live()
    return "[sim: inspection " .. (I and (I.id .. " lines " .. tostring(I.lines) .. " latest " .. tostring(I.tier or "none") .. " grounds " .. tostring(I.grounds or "none")
        .. " pending " .. tostring(I.pending and I.pending.v or "none")) or "none live") .. "]"
end

-- ---------------------------------------------------------------- MD -> Lua
-- (literal RegisterEvent calls: the Forge's cross-file validator finds listeners by their call text - #399b)
if RegisterEvent then
    RegisterEvent("AIChat.inspect_open", function(_, p) local ok, e = pcall(A.InspectOnOpen, p); if not ok then log("inspect_open failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_done", function(_, p) local ok, e = pcall(A.InspectOnDone, p); if not ok then log("inspect_done failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_dropped", function(_, p) local ok, e = pcall(A.InspectOnDropped, p); if not ok then log("inspect_dropped failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_outcome", function(_, p) local ok, e = pcall(A.InspectOnOutcome, p); if not ok then log("inspect_outcome failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_abort", function(_, p) local ok, e = pcall(A.InspectOnAbort, p); if not ok then log("inspect_abort failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_overtaken", function(_, p) local ok, e = pcall(A.InspectOnOvertaken, p); if not ok then log("inspect_overtaken failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_lost", function(_, p) local ok, e = pcall(A.InspectOnLost, p); if not ok then log("inspect_lost failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_ended", function(_, p) local ok, e = pcall(A.InspectOnEnded, p); if not ok then log("inspect_ended failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.inspect_ttl", function(_, p) local ok, e = pcall(A.InspectOnTtl, p); if not ok then log("inspect_ttl failed: " .. tostring(e)) end end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.InspectHydrate) end   -- #781 never write before the read
pcall(A.InspectHydrate)
log("aic_inspect.lua loaded")
