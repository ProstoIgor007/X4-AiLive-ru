-- aic_personnel.lua - #886/#887 S1 THE ADMIRAL'S ORDER (Personnel Core v2 final, Notion "Personnel Core v2-final"; sections 4,
-- 6, 10-13). Ken 2026-10-27: "this is where we prove that we can demote officers, and take their ship away ... he gets taken out
-- of the chain of command". The player is the Commander-in-Chief; from an officer's file (CORPS > ROSTER > DISCIPLINE) he may
-- reduce him, take his ship, relieve him of his post and bar him from promotion and posting - without a hearing, by his own
-- order. Code EXECUTES the order: no model decides whether it stands. The officer answers it afterwards in his own voice (one
-- call - before the order takes effect when "Hear him before an order takes effect" is ON), and his record keeps the facts.
--
--   the stores        aic_personnel (bars, the orders and their steps, the personnel queue) and aic_personnel_roster (who was
--                     acted on, and where he is) - each read before it is ever written (#781 GuardStore)
--   the bars          6 / 12 / 24 / 48 service days (a service day is one game hour); only the Admiral sets or lifts one
--   the order         RELIEVE (his seat succeeds like a loss, but says relieved), REDUCE (aic_rank RankSet, versioned), BAR,
--                     SHIP (MD Justice_ship: his helm to the best of her crew, read back by seed - only ok=1 is a success),
--                     then ONE comm with every step's real outcome
--   the queue         his card's mirror and facts reach him without a lost update: the open correspondent's card is the chat
--                     lane's (it applies the queue just before its own store), anyone else's through WithCard - and the
--                     entry is kept a while, applied once (the card remembers it), so a lane copy read before the write
--                     cannot store over it
--   Orders of the Day SHIP NOT TAKEN (retry / file), SHIPS UNDER A LIEUTENANT (release / keep), RESTORED (he holds a helm again)
-- Loaded after aic_rank / aic_corps / aic_whereabouts (ui.xml, before aic_tune); every cross-file lookup is made at call time.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PERSONNEL] " .. tostring(m)) end end
local function day() return (A.GameDay and A.GameDay()) or 0 end
local function gsec() return (A.GameSeconds and A.GameSeconds()) or 0 end
local function tokOf(seed)
    local sd = tostring(seed or "")
    if sd == "" or sd == "nil" then return nil end
    return "npc" .. sd:gsub("%-", "m")
end
local function seedOf(tok)
    local s = tostring(tok or ""):match("^npc(.+)$")
    return s and (s:gsub("^m", "-")) or nil
end
local function clip(s, n) return (A.RankClip and A.RankClip(s, n)) or tostring(s or ""):sub(1, n) end
local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end
local function title(r) return (A.CorpsTitle and A.CorpsTitle(r)) or tostring(r or "") end
local function rankN(r) return (A.RankN and A.RankN(r)) or 0 end

A.PERSONNEL = { BARS = { 6, 12, 24, 48 }, BAR_DEFAULT = 24, ACTS_OPEN = 6, CLOSED_KEEP = 2, CLOSED_DAYS = 24, ROSTER_MAX = 24, BARS_MAX = 16,
                PEND_MAX = 12, PEND_TTL = 900, RIPPLE_MAX = 12, CRIT_RETRIES = 3, ANSWER_TOKENS = 700, WHERE_MAX = 10, HEAR_WAIT = 120 }
A._persAsked = A._persAsked or {}   -- the hearings asked THIS session (an answer asked before a reload never comes)
-- THE CAUSE comes from a fixed list (Personnel Core v2 13 S1); two are offered only when the record holds them
A.PERSONNEL_CAUSES = {
    { id = "confidence", text = "loss of confidence" },
    { id = "trust", text = "breach of trust", needs = "breach" },
    { id = "board", text = "a board's finding", needs = "board" },
    { id = "misconduct", text = "misconduct" },
}
local CAUSE_BY = {}
for _, c in ipairs(A.PERSONNEL_CAUSES) do CAUSE_BY[c.id] = c end
local TOKEN, TOKEN_R = "aic_personnel", "aic_personnel_roster"

-- ---------------------------------------------------------------- the stores
-- P = { v, bars = { [tok] = { u, n, by, why, post, d, days, seed, x, xd } }, acts = { [id] = act }, pend = { [tok] = { entries } } }
-- R = { v, roster = { [tok] = { seed, n, r, fate, where = { st, ship, id, role, sec, t }, act } }, gone = { [tok] = d } }
A.PERSONNEL_ROSTER_V = 1
local function newP() return { v = 1, bars = {}, acts = {}, pend = {} } end
local function newR() return { v = A.PERSONNEL_ROSTER_V, roster = {}, gone = {} } end
local loadingP, loadingR = false, false
local waiting = {}
local function ready() return type(A._personnel) == "table" and type(A._persRoster) == "table" end
local function wake()
    if not ready() then return end
    local w = waiting
    waiting = {}
    for _, f in ipairs(w) do pcall(f) end
end
-- what the save keeps (G1-14: <= 8 KB at its worst). An order's id is its key; what is already on his record (his answer, once
-- the order is closed) or said once (the relief's text) is not kept twice; long words are clipped
local function slimAct(a)
    local o = {}
    for k, v in pairs(a) do o[k] = v end
    o.id, o.ripple, o.tok, o.seed = nil, nil, nil, nil   -- the id is the key; his token is in the id, his seed in his token
    if type(o.relieved) == "table" then o.relieved = { scope = o.relieved.scope, bid = o.relieved.bid }; o.relieveScope, o.relieveBid = nil, nil end
    o.answer = nil   -- his answer is on his record (a fact) the moment it comes; the panel shows it this session
    if o.steps and o.steps.REDUCE then o.v0 = nil end
    if not (o.steps and o.steps.SHIP == "waiting:critical") then o.critAt = nil end
    if o.state ~= "hearing" then o.hearAt = nil end   -- a hearing's clock matters only while it waits
    if o.state == "closed" then
        o.critRetries = nil
        -- the comm is sent: the lines need only the ship, her id, her new captain and the ships under her
        if type(o.shipRes) == "table" then o.shipRes = { ship = o.shipRes.ship, id = o.shipRes.id, new = o.shipRes.new, subs = o.shipRes.subs } end
    end
    if o.shipWhy then o.shipWhy = clip(o.shipWhy, 100) end
    if o.via == "panel" then o.via = nil end
    return o
end
function A.PersonnelSlim(P)
    local out = { v = P.v, bars = P.bars, pend = P.pend, acts = {} }
    for id, a in pairs(P.acts or {}) do out.acts[id] = slimAct(a) end
    return out
end
local function saveP()
    if type(A._personnel) ~= "table" or not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.personnel = A.PersonnelSlim(A._personnel)
    A.StoreCard(TOKEN, c)
end
local function saveR()
    if A._persRosterFutureV then return end
    if type(A._persRoster) ~= "table" or not (A.StoreCard and A.NewCard) then return end
    A._persRoster.v = A.PERSONNEL_ROSTER_V
    local c = A.NewCard()
    c.sv = A.PERSONNEL_ROSTER_V
    c.roster = A._persRoster
    A.StoreCard(TOKEN_R, c)
end
A.PersonnelSave = function() saveP(); saveR() end
function A.PersonnelHydrateP()
    if type(A._personnel) == "table" or loadingP or not A.LoadCard then return end
    loadingP = true
    A.LoadCard(TOKEN, function(card)
        loadingP = false
        local P = (type(card) == "table" and type(card.personnel) == "table") and card.personnel or newP()
        P.bars, P.acts, P.pend = P.bars or {}, P.acts or {}, P.pend or {}
        for id, a in pairs(P.acts) do   -- the id is the key in the save; his token is in it, his seed in his token
            a.id, a.steps = a.id or id, a.steps or {}
            a.tok = a.tok or tostring(id):match("^ord:(.-):%-?%d+$")
            a.seed = a.seed or seedOf(a.tok) or ""
            -- review (engine-save 1): the answer a hearing waited for died with the session that asked for it - the order is
            -- heard (no answer) and waits to be given or withdrawn, never stuck
            if a.state == "hearing" then
                a.state, a.answered = "heard", true
                log("ORDER " .. tostring(id) .. " - his answer was lost to a reload; the order waits to be given or withdrawn")
            end
        end
        A._personnel = P
        -- the queue in the save (an act held for a channel that a reload closed) is written once more - each entry applies once
        local mem = A._pendingPersonnel or {}
        A._pendingPersonnel = P.pend
        for tok, l in pairs(mem) do
            for _, e in ipairs(l) do A._pendingPersonnel[tok] = A._pendingPersonnel[tok] or {}; table.insert(A._pendingPersonnel[tok], e) end
        end
        A._persFlushAtLoad = true
        local open = 0
        for _, a in pairs(P.acts) do if a.state ~= "closed" then open = open + 1 end end
        log("personnel records read: " .. count(P.bars) .. " bar(s), " .. count(P.acts) .. " order(s) (" .. open .. " open), " .. count(P.pend) .. " queued")
        wake()
    end)
end
function A.PersonnelHydrateR()
    if type(A._persRoster) == "table" or loadingR or not A.LoadCard then return end
    loadingR = true
    A.LoadCard(TOKEN_R, function(card)
        loadingR = false
        A._persRosterFutureV = nil
        local rawR = type(card) == "table" and card.roster or nil
        local sv = (type(card) == "table" and tonumber(card.sv)) or (type(rawR) == "table" and tonumber(rawR.v)) or nil
        if sv and sv > A.PERSONNEL_ROSTER_V then
            A._persRosterFutureV = sv
            log("personnel roster schema v" .. sv .. " > supported v" .. A.PERSONNEL_ROSTER_V .. " - holding writes")
        elseif type(rawR) == "table" and sv == nil then
            log("personnel roster migrated schema v0 -> v" .. A.PERSONNEL_ROSTER_V)
        end
        local R = (type(rawR) == "table") and rawR or newR()
        R.roster, R.gone = R.roster or {}, R.gone or {}
        R.v = sv or A.PERSONNEL_ROSTER_V
        A._persRoster = R
        log("personnel roster read: " .. count(R.roster) .. " officer(s) on it")
        wake()
    end)
end
function A.PersonnelEnsure(cb)
    if ready() then if cb then pcall(cb) end return end
    if cb then waiting[#waiting + 1] = cb end
    A.PersonnelHydrateP()
    A.PersonnelHydrateR()
end
-- every record the order needs: the corps, the rank registry, honours, confidence and these two
function A.PersonnelEnsureAll(cb)
    local miss = {}
    if type(A._corps) ~= "table" then miss[#miss + 1] = "corps"; if A.CorpsEnsure then pcall(A.CorpsEnsure) end end
    if A._rankRegistry == nil then miss[#miss + 1] = "ranks"; if A.RankRegistryEnsure then pcall(A.RankRegistryEnsure) end end
    if A._honours == nil then miss[#miss + 1] = "honours"; if A.HonoursEnsure then pcall(A.HonoursEnsure) end end
    if A._conf == nil then miss[#miss + 1] = "confidence"; if A.ConfEnsure then pcall(A.ConfEnsure) end end
    if not ready() then miss[#miss + 1] = "personnel"; A.PersonnelEnsure() end
    if #miss == 0 then if cb then pcall(cb) end return true end
    return false, miss
end

-- ---------------------------------------------------------------- settings (kept with the corps, per save: st.personnel)
function A.PersonnelCfg()
    local st = A._corps
    if type(st) ~= "table" then return nil end
    local c = type(st.personnel) == "table" and st.personnel or {}
    local bar = tonumber(c.bar) or A.PERSONNEL.BAR_DEFAULT
    local okBar = false
    for _, b in ipairs(A.PERSONNEL.BARS) do if b == bar then okBar = true end end
    return { hear = c.hear == true, bar = okBar and bar or A.PERSONNEL.BAR_DEFAULT }
end
function A.PersonnelSetCfg(key, v)
    local st = A._corps
    if type(st) ~= "table" then return false end
    st.personnel = type(st.personnel) == "table" and st.personnel or {}
    if key == "hear" then st.personnel.hear = (v == true) or nil
    elseif key == "bar" then
        local n = tonumber(v)
        for _, b in ipairs(A.PERSONNEL.BARS) do if b == n then st.personnel.bar = n end end
    else return false end
    if A.CorpsSave then A.CorpsSave() end
    log("SETTING " .. tostring(key) .. " = " .. tostring(st.personnel[key]))
    return true
end

-- ---------------------------------------------------------------- bars and status (4.8)
-- -> barred, untilDay, cause, by. Before the records are read a WRITE caller is held ("records not read", "pending"); a
-- display or succession caller (opts.read) is not, and that is logged once
function A.PersonnelBarred(tok, what, opts)
    local P = A._personnel
    if type(P) ~= "table" then
        if opts and opts.read then
            if not A._persUnreadLogged then A._persUnreadLogged = true; log("bars not read - succession unchecked") end
            return false
        end
        A.PersonnelEnsure()
        return true, nil, "records not read", "pending"
    end
    local b = P.bars and P.bars[tostring(tok)]
    if type(b) ~= "table" or b.x then return false end
    if (tonumber(b.u) or 0) <= day() then return false end   -- ran out; the census tick records it
    if what == "post" and b.post == false then return false end
    return true, tonumber(b.u), tostring(b.why or ""), b.by
end
function A.PersonnelStatus(tok)
    if A.PersonnelBarred(tok, "promote", { read = true }) then return "barred" end
    local R = A._persRoster
    local e = type(R) == "table" and R.roster[tostring(tok)] or nil
    if e and type(e.where) == "table" and e.where.st == "missing" then return "missing" end
    return nil
end

-- ---------------------------------------------------------------- his card, without a lost update (4.4, EC2)
A._pendingPersonnel = A._pendingPersonnel or {}
-- the save keeps only what is still held for a channel (an entry already written is on his card; the queue keeps it a while in
-- memory only, for a chat copy read before that write) - so the store stays small (G1-14)
local function pendStore()
    if type(A._personnel) ~= "table" then return end
    local keep = {}
    for tok, l in pairs(A._pendingPersonnel) do
        for _, e in ipairs(l) do
            if not e.w then keep[tok] = keep[tok] or {}; table.insert(keep[tok], { m = e.m }) end
        end
    end
    A._personnel.pend = keep
end
local function pendCount()
    local n = 0
    for _, l in pairs(A._pendingPersonnel) do n = n + #l end
    return n
end
local function compact(m)
    -- the queue is in the save: its facts are clipped (the card's own fact is clipped at 300 anyway)
    local out = { d = m.d, rank = m.rank, rankV = m.rankV, clearActing = m.clearActing, trust = m.trust, facts = {} }
    for _, f in ipairs(m.facts or {}) do out.facts[#out.facts + 1] = { t = clip(f.t, 200), w = f.w, c = f.c } end
    return out
end
-- one entry for his card: queued (kept until his chat lane stores it, or a while), and written now unless he is the one the
-- player is talking to (then the lane, or the channel's close, writes it)
-- review (engine-save 4): "open" = the chat window is up AND he is its correspondent - the menu's context outlives the window
local function isOpen(tok)
    local tm = rawget(_G, "X4_Terminal_Menu")
    return (type(tm) == "table" and tm.active == true and A.IsOpenCorrespondent and A.IsOpenCorrespondent(tok)) and true or false
end
A.PersonnelIsOpen = isOpen
-- review (engine-save 6): an entry is WRITTEN (w) only when the store that carries it is made - inside the mutator - never when
-- it is asked for; q = a WithCard is under way for it (the close flush leaves it to that one). The save keeps every entry not
-- yet written, so a save between the request and the write loses nothing; the save follows on the next poll
local function written(e)
    e.w, e.t = true, gsec()
    A._persPendDirty = true
end
function A.PersonnelCardWrite(tok, m)
    tok = tostring(tok or "")
    if tok == "" or type(m) ~= "table" then return end
    local open = isOpen(tok)
    local l = A._pendingPersonnel[tok] or {}
    local e = { m = compact(m), t = gsec(), w = false, q = (not open) or nil }
    l[#l + 1] = e
    A._pendingPersonnel[tok] = l
    -- bounded: the oldest entry already written goes first (it is on his card)
    while pendCount() > A.PERSONNEL.PEND_MAX do
        local victim
        for k, lst in pairs(A._pendingPersonnel) do
            for i, e in ipairs(lst) do if e.w and (not victim or e.t < victim.e.t) then victim = { k = k, i = i, e = e } end end
        end
        if not victim then break end
        table.remove(A._pendingPersonnel[victim.k], victim.i)
        if #A._pendingPersonnel[victim.k] == 0 then A._pendingPersonnel[victim.k] = nil end
    end
    pendStore()
    saveP()
    if not open and A.WithCard and A.RankApplyMirror then
        A.WithCard(tok, function(c)
            if A.RankReconcile then pcall(A.RankReconcile, tok, c) end
            A.RankApplyMirror(c, m)
            written(e)
        end)
    end
    log("CARD " .. tok .. " " .. tostring(m.d) .. (open and " held for the open channel - his chat stores it" or " written"))
end
-- THE CHAT LANE, just before it stores the card it holds (aic_uix SendDirectChat): every entry queued for him lands in it
function A.PersonnelPendingApply(tok, card)
    tok = tostring(tok or "")
    local l = A._pendingPersonnel[tok]
    if type(l) ~= "table" or #l == 0 or type(card) ~= "table" or not A.RankApplyMirror then return 0 end
    local n = 0
    for _, e in ipairs(l) do if A.RankApplyMirror(card, e.m) then n = n + 1 end end
    A._pendingPersonnel[tok] = nil
    pendStore()
    saveP()
    log("CARD " .. tok .. " " .. #l .. " personnel entr" .. ((#l == 1) and "y" or "ies") .. " in the chat's own store (" .. n .. " new)")
    return n
end
-- the channel closed (AIChat.close), or the game loaded: what was held for a channel is written now, in order
function A.PersonnelPendingFlush()
    local n = 0
    for tok, l in pairs(A._pendingPersonnel) do
        local todo = {}
        for _, e in ipairs(l) do if not e.w and not e.q then todo[#todo + 1] = e; e.q = true end end   -- kept a while after (a late chat store)
        if #todo > 0 and A.WithCard and A.RankApplyMirror then
            n = n + #todo
            A.WithCard(tok, function(c)
                if A.RankReconcile then pcall(A.RankReconcile, tok, c) end
                for _, e in ipairs(todo) do A.RankApplyMirror(c, e.m); written(e) end
            end)
        end
    end
    if n > 0 then pendStore(); saveP(); log("CARD flush: " .. n .. " entr" .. ((n == 1) and "y" or "ies") .. " held for a channel written") end
    return n
end
local function pendPrune()
    local now, n = gsec(), 0
    for tok, l in pairs(A._pendingPersonnel) do
        for i = #l, 1, -1 do
            if l[i].w and now - (tonumber(l[i].t) or now) > A.PERSONNEL.PEND_TTL then table.remove(l, i); n = n + 1 end
        end
        if #l == 0 then A._pendingPersonnel[tok] = nil end
    end
    if n > 0 then pendStore() end
    return n
end
local function fact(tok, d, text, w, cat)
    A.PersonnelCardWrite(tok, { d = d, facts = { { t = text, w = w or 11, c = cat or "career" } } })
end

-- ---------------------------------------------------------------- the announcement
local function comm(title_, body, pri)
    log("COMM " .. tostring(title_) .. ": " .. tostring(body))
    if not AddUITriggeredEvent then return end
    -- CLAUDE VOICE-ALL V8 (AGENT-WAYS)
    if A.VoicePersonnel and A.VoicePersonnel(title_, body, pri or "normal", "") then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title_, body = body, sender = "Fleet Personnel",
        priority = pri or "normal", cmdid = "" }) end)
end
local function corpsLog(who, what)
    local st = A._corps
    if type(st) ~= "table" then return end
    st.log = st.log or {}
    table.insert(st.log, 1, { d = day(), what = what, who = who })
    while #st.log > 40 do table.remove(st.log) end
end

-- ---------------------------------------------------------------- the roster of the acted-on
local function rosterRow(tok)
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do if o.token == tok then return o end end
end
local function rosterTouch(tok, fields)
    local R = A._persRoster
    if type(R) ~= "table" then return end
    local e = R.roster[tok] or {}   -- his seed is in his token (seedOf)
    for k, v in pairs(fields or {}) do e[k] = v end
    e.n = clip(e.n, 32)
    R.roster[tok] = e
    -- bounded: the longest untouched entry leaves (its order is on his card) - never one with an order still open or a bar in
    -- force (his file and LIFT BAR stay in reach); a man off his helm whose RESTORED watch is live leaves only after the rest
    -- (review law-ui 9). At most 16 bars + 6 open orders are protected, inside the 24.
    while count(R.roster) > A.PERSONNEL.ROSTER_MAX do
        local victim, vt, vcrew
        for k, x in pairs(R.roster) do
            local act = x.act and A._personnel and A._personnel.acts[x.act]
            local keep = (act and act.state ~= "closed") or A.PersonnelBarred(k, "post", { read = true })
            local crew = (x.tk and not x.rs) and true or false
            if not keep and (not victim or (vcrew and not crew) or (vcrew == crew and (tonumber(x.t) or 0) < vt)) then
                victim, vt, vcrew = k, tonumber(x.t) or 0, crew
            end
        end
        if not victim then break end
        R.roster[victim] = nil
    end
    saveR()
end
A.PersonnelRosterTouch = rosterTouch   -- the gate drives it (personnelgate S_EVICT)

-- the CORPS roster lists the census (the captains at a helm); an officer the order took off his helm is on it no longer - he
-- is listed from here, NOT IN COMMAND, where the engine last found him, so his file (his bar, LIFT BAR) stays in reach
function A.PersonnelRosterExtra(officers)
    local R = A._persRoster
    if type(R) ~= "table" then return officers end
    local seen, extra = {}, {}
    for _, o in ipairs(officers or {}) do seen[o.token] = true end
    for tok, e in pairs(R.roster) do
        local w = type(e.where) == "table" and e.where or nil
        -- review (engine-save 9): gone, missing or adrift he is still listed - whereabouts unknown - so his bar stays in reach
        if not seen[tok] and w and not e.fate then
            local known = (w.st == "crew" or w.st == "post")
            extra[#extra + 1] = { token = tok, seed = seedOf(tok), name = e.n, ship = known and (w.ship or "?") or "", id = known and (w.id or "") or "", cls = "", subs = 0,
                                  sector = w.sec or "", crew = true, role = known and w.role or nil, where = known and w.st or "unknown" }
        end
    end
    if #extra == 0 then return officers end
    table.sort(extra, function(x, y) return tostring(x.name) < tostring(y.name) end)
    local out = {}
    for _, o in ipairs(officers or {}) do out[#out + 1] = o end
    for _, o in ipairs(extra) do out[#out + 1] = o end
    return out
end

-- ---------------------------------------------------------------- relief and succession (4.9)
local THE_ADMIRAL = "order of the Commander-in-Chief"
-- THE ONE RELIEF ENTRY: o = { why, by, kind, decision, quiet, conf, vacant } -> ok, text, res
function A.PersonnelRelieve(bid, o)
    o = type(o) == "table" and o or {}
    local st = A._corps
    if type(st) ~= "table" or not A.CorpsRelieveSucceed then return false, "the Officer Corps is not loaded yet" end
    local occ = st.seat and st.seat[bid]
    if not occ then return false, "that post is vacant" end
    -- review (both, finding 1/2): an order names HIM - whoever holds the seat now is relieved only if he is the man named
    if o.tok and tostring(occ.t) ~= tostring(o.tok) then
        log("RELIEVE refused " .. tostring(bid) .. ": held by " .. tostring(occ.n) .. ", not the man the order names (" .. tostring(o.tok) .. ")")
        return false, "he no longer holds that post"
    end
    local b = A.CorpsLayout().byId[bid]
    local kind = o.kind or "relief"
    local by = o.by or THE_ADMIRAL
    local why = tostring(o.why or "")
    local res, text
    if o.vacant == true then -- CODEX CL3/DEC73: vacate this post only; no acting appointment or ship/rank action.
        if not (A.CorpsRelieve and A.CorpsSave) then return false, "the posting owner is unavailable" end
        local removed, reason = A.CorpsRelieve(st, bid, why, day())
        if not removed then return false, reason end
        if o.decision and st.log and st.log[1] then -- CODEX CL3: attribution travels in the actual persisted posting log.
            st.log[1].decision, st.log[1].billet, st.log[1].token = tostring(o.decision), bid, tostring(occ.t)
        end
        A.CorpsSave()
        res = { dead = occ, billet = bid, vacant = true }
        text = tostring(occ.n) .. " is relieved of " .. b.scope .. " by " .. by .. ((why ~= "") and (": " .. why) or "")
            .. ". The post is left vacant by this decision; their rank and helm are unchanged."
    else
        res, text = A.CorpsRelieveSucceed(bid, why, by, kind)
        if not res then return false, text end
    end
    local dec = tostring(o.decision or ("rel:" .. tostring(occ.t) .. ":" .. gsec()))
    if kind == "relief" then
        if o.conf ~= false and A.ConfEvent then pcall(A.ConfEvent, occ.t, "relieved_order", dec .. ":relief") end   -- its own evidence id: the reduction's is the order's
        if A.CareerOnRelieved then pcall(A.CareerOnRelieved, occ.t, "relieved of " .. b.scope) end
        fact(occ.t, dec .. ":relief", "[records] I was relieved of command of " .. b.scope .. " by " .. by .. ((why ~= "") and (". Cause: " .. why) or "") .. ".", 12)
    end
    if res.acting then
        fact(res.acting.t, dec .. ":acting", "[records] I took ACTING command of " .. b.scope .. " when " .. tostring(occ.n)
            .. ((kind == "promotion") and " left it on promotion." or (" was relieved by " .. by .. ".")), 11)
    end
    rosterTouch(occ.t, { n = occ.n, t = gsec() })
    log("RELIEVE " .. tostring(occ.n) .. " " .. tostring(bid) .. " kind=" .. kind .. " by=" .. by .. " d=" .. dec .. (res.acting and (" acting=" .. tostring(res.acting.n)) or " vacant"))
    if not o.quiet then comm("RELIEVED - " .. b.scope, text, "high") end
    return true, text, res
end
-- the seat follows the rank (4.4): more than one grade below his seat, any grade below in "discipline" mode, or a posting bar
-- = relieved; exactly one grade below otherwise = the seat is held ACTING again
function A.PersonnelSeatCheck(tok, mode, req)
    local st = A._corps
    tok = tostring(tok or "")
    local bid = type(st) == "table" and st.by and st.by[tok] or nil
    if not bid then return nil end
    local occ, b = st.seat[bid], A.CorpsLayout().byId[bid]
    local own = A.RankEffective and A.RankEffective(tok) or occ.r
    local gap = rankN(b.rank) - rankN(own)
    local barred = A.PersonnelBarred(tok, "post", { read = true })
    local dec = req and req.decision or nil
    -- Ordinary rank follow-up must preserve the exercise waiver. An explicit disciplinary order or bar still applies.
    if occ.x == "exercise" and mode ~= "discipline" and not barred then return nil end
    if barred or gap > 1 or (mode == "discipline" and gap > 0) then
        local cause = (req and req.w) or (barred and "barred from posting") or "his rank no longer meets the post"
        local ok, text = A.PersonnelRelieve(bid, { why = cause, by = THE_ADMIRAL, kind = "relief", decision = dec, quiet = dec ~= nil, tok = tok })
        local act = dec and A._personnel and A._personnel.acts[tostring(dec)]
        if act and ok then act.steps.RELIEVE = "ok"; act.relieved = act.relieved or { scope = b.scope, text = text, bid = bid } end
        return ok and "relieved" or nil
    elseif gap == 1 and not occ.a then
        occ.a, occ.r = true, own
        corpsLog(occ.n, "ACTING again - " .. b.scope)
        if A.CorpsSave then A.CorpsSave() end
        log("SEAT " .. tostring(occ.n) .. " " .. bid .. " ACTING again (one grade below the post)")
        return "acting"
    end
    return nil
end
-- the repair plan the board computed inside a draw, run on the next poll (EC7)
A._persRepair = A._persRepair or nil
function A.PersonnelRepairLater(plan, relieve)
    if #(plan or {}) + #(relieve or {}) == 0 then return end
    A._persRepair = { plan = plan or {}, relieve = relieve or {} }
end
local function repairNow()
    local job = A._persRepair
    if not job then return end
    A._persRepair = nil
    local st = A._corps
    if type(st) ~= "table" then return end
    if #job.plan > 0 and A.CorpsRepairApply then
        local fixed = A.CorpsRepairApply(st, job.plan, day())
        if #fixed > 0 then
            log("REPAIR: " .. #fixed .. " seat(s) confirmed above the holder's rank are acting again: " .. table.concat(fixed, ", "))
            if A.CorpsSave then A.CorpsSave() end
        end
    end
    for _, r in ipairs(job.relieve) do
        if st.seat[r.bid] and st.seat[r.bid].t == r.t then
            A.PersonnelRelieve(r.bid, { why = r.why, by = "Fleet Personnel", kind = "relief", conf = false, tok = r.t })
        end
    end
end

-- ---------------------------------------------------------------- the order (4.10)
local function admissible(tok, n)
    local out = {}
    for _, c in ipairs(A.PERSONNEL_CAUSES) do
        local ok = true
        if c.needs == "breach" then ok = type(A._ciBreach) == "table" and type(A._ciBreach[tok]) == "table" and A._ciBreach[tok].known == true end
        if c.needs == "board" then
            ok = false
            for _, r in ipairs(type(A._boards) == "table" and A._boards.list or {}) do
                -- review (law-ui 11): HIS board, by token (X4 names collide); a record from before tokens were kept, by name
                local his = (r.tok ~= nil and tostring(r.tok) == tostring(tok)) or (r.tok == nil and r.who == n)
                if his and (r.finding == "concern noted" or r.finding == "reprimand" or r.finding == "relief recommended") then ok = true end
            end
        end
        if ok then out[#out + 1] = c end
    end
    return out
end
A.PersonnelCauses = admissible
local function openActFor(tok)
    for id, a in pairs(type(A._personnel) == "table" and A._personnel.acts or {}) do
        if a.tok == tok and a.state ~= "closed" then return a, id end
    end
end
A.PersonnelOpenAct = openActFor
-- what the order does, in words (the panel's summary, the officer's prompt, the log)
-- whose: "his" (the file, the log), "your" (his prompt), "my" (his own record)
local function stepsText(a, whose)
    whose = whose or "his"
    local p = {}
    if a.reduceTo then p[#p + 1] = "reduced to " .. title(a.reduceTo) end
    if a.relieve then p[#p + 1] = "relieved of " .. tostring(a.relieveScope or (type(a.relieved) == "table" and a.relieved.scope) or (whose .. " post")) end
    if a.ship then p[#p + 1] = whose .. " ship taken" end
    if a.bar then p[#p + 1] = "barred from promotion and posting for " .. a.bar .. " service days" end
    return table.concat(p, "; ")
end
A.PersonnelStepsText = stepsText
-- review (law-ui 7): what the order DID - each step that took effect, never the plan
local function outcomeText(a, whose)
    whose = whose or "his"
    local p, s = {}, a.steps or {}
    if s.REDUCE == "ok" then p[#p + 1] = "reduced to " .. title(a.reduceTo) end
    if type(a.relieved) == "table" then p[#p + 1] = "relieved of " .. tostring(a.relieved.scope) end
    if s.SHIP == "ok" then p[#p + 1] = whose .. " ship taken" end
    if s.BAR == "ok" then p[#p + 1] = "barred from promotion and posting until service day " .. tostring(a.barUntil) end
    return table.concat(p, "; ")
end
-- ...and what it did not do, said plainly ("your" = his prompt, "my" = his record)
-- live 2026-10-27 (Ho t'Plt, USS Enterprise): the engine's reason is written for the commander ("No one aboard can take her. He keeps
-- the helm ..."); in his own prompt he read it as "the ship remains unmanned". In his voice the reason is said to him, or by him.
local SHIP_WHY = {
    nocrew = { your = "no one aboard could take her helm - you keep it, out of the chain, until a crew is sent",
               my = "no one aboard could take her helm - I keep it, out of the chain, until a crew is sent" },
}
local function notDoneText(a, whose)
    whose = whose or "his"
    local p, s = {}, a.steps or {}
    if a.reduceTo and s.REDUCE and s.REDUCE ~= "ok" then p[#p + 1] = "the reduction was not recorded (" .. tostring(s.REDUCE):gsub("^%a+:", "") .. ")" end
    local sc = tostring(s.SHIP or ""):match("^%a+:(%w+)")
    local sw = sc and SHIP_WHY[sc] and SHIP_WHY[sc][whose]
    if a.ship and s.SHIP and s.SHIP ~= "ok" then p[#p + 1] = "the hand-over of " .. whose .. " ship did not take place (" .. (sw or tostring(a.shipWhy or tostring(s.SHIP):gsub("^%a+:", "")):gsub("%.$", "")) .. ")" end
    if a.relieve and not a.relieved and s.RELIEVE then p[#p + 1] = whose .. " post was not taken (" .. tostring(s.RELIEVE):gsub("^%a+:", "") .. ")" end
    return table.concat(p, "; ")
end
A.PersonnelOutcomeText = outcomeText
A.PersonnelNotDoneText = notDoneText
-- an order whose steps have all resolved (none pending on the engine, none waiting for a manoeuvre)
local function settled(a)
    for _, k in ipairs({ "RELIEVE", "REDUCE", "BAR", "SHIP" }) do
        local s = tostring(a.steps and a.steps[k] or "")
        if s:find("^pending") or s:find("^waiting") then return false end
    end
    return true
end
-- a closed order stays 24 service days (at most CLOSED_KEEP at a time), then leaves the store - its summary stays on his record first:
-- nothing is deleted unrecorded. Never while a step is still under way (review: a RETRY in flight was pruned and its ok=1 lost);
-- a line left unanswered for 24 service days is settled by the records first (filed / kept), each said (review engine-save 8)
local function trimActs()
    local P = A._personnel
    if type(P) ~= "table" then return false end
    local changed, now = false, day()
    for id, a in pairs(P.acts) do
        if a.state == "closed" and settled(a) and now - (tonumber(a.closed) or now) >= A.PERSONNEL.CLOSED_DAYS then
            if a.shipLine == "failed" then
                a.shipLine = "filed"
                fact(a.tok, id .. ":filed", "[records] The hand-over of my ship ordered on service day " .. tostring(a.d) .. " was never made; Fleet Personnel filed it and I kept the helm.", 9)
                corpsLog(a.n, "CAREER the hand-over of his ship was never made - filed after " .. A.PERSONNEL.CLOSED_DAYS .. " service days")
                log("ORDER " .. id .. " SHIP NOT TAKEN unanswered " .. A.PERSONNEL.CLOSED_DAYS .. " service days - filed")
                changed = true
            elseif a.shipLine == "open" or a.shipLine == "releasing" then
                local was = a.shipLine
                a.shipLine = "kept"
                corpsLog(a.shipRes and a.shipRes.new or a.n, "CAREER keeps the ships under the " .. tostring(a.shipRes and a.shipRes.ship or "ship")
                    .. ((was == "releasing") and " - the release was never confirmed" or " - no order given in " .. A.PERSONNEL.CLOSED_DAYS .. " service days"))
                log("ORDER " .. id .. " SHIPS UNDER A LIEUTENANT " .. was .. " " .. A.PERSONNEL.CLOSED_DAYS .. " service days - kept")
                changed = true
            end
        end
    end
    local closed = {}
    for id, a in pairs(P.acts) do
        if a.state == "closed" and settled(a) and (a.shipLine == nil or a.shipLine == "filed" or a.shipLine == "kept" or a.shipLine == "released") then
            closed[#closed + 1] = { id = id, a = a }
        end
    end
    table.sort(closed, function(x, y) return (tonumber(x.a.closed) or 0) < (tonumber(y.a.closed) or 0) or ((tonumber(x.a.closed) or 0) == (tonumber(y.a.closed) or 0) and x.id < y.id) end)
    for i, x in ipairs(closed) do
        if #closed - i + 1 > A.PERSONNEL.CLOSED_KEEP or now - (tonumber(x.a.closed) or now) >= A.PERSONNEL.CLOSED_DAYS then
            if not x.a.withdrawn then   -- a withdrawn order's record was written when it was withdrawn
                local did = outcomeText(x.a, "my")
                A.PersonnelCardWrite(x.a.tok, { d = x.id .. ":kept", facts = { { t = "[records] On service day " .. tostring(x.a.d) .. " the Commander-in-Chief ordered,"
                    .. " without a hearing: " .. ((did ~= "") and did or "it took no effect") .. ". Cause: " .. tostring(x.a.cause) .. ".", w = 9, c = "career" } } })
            end
            P.acts[x.id] = nil
            changed = true
            log("ORDER " .. x.id .. " leaves the store; its summary is on his record")
        end
    end
    return changed
end
-- HIS REPRESENTATIONS: his own words on the order (before it takes effect when the setting asks for it, else after) - one call.
-- review (law-ui 13): the house JSON decoder first; the fallback reads the string to its closing quote, escapes and all
local function answerParse(raw)
    local t = tostring(raw or "")
    local ans
    local okD, obj = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(t)) or (A.DecodeJsonObject and A.DecodeJsonObject(t)) or nil end)
    if okD and type(obj) == "table" and type(obj.answer) == "string" then ans = obj.answer end
    if not ans then
        local _, e = t:find('"answer"%s*:%s*"')
        if e then
            local out, i = {}, e + 1
            while i <= #t do
                local ch = t:sub(i, i)
                if ch == "\\" then
                    local nx = t:sub(i + 1, i + 1)
                    out[#out + 1] = (nx == "n" or nx == "t" or nx == "r") and " " or nx
                    i = i + 2
                elseif ch == '"' then break
                else out[#out + 1] = ch; i = i + 1 end
            end
            ans = table.concat(out)
        end
    end
    if not ans or #ans < 4 then return nil end
    return clip(ans:gsub("%s+", " "), 400)
end
A.PersonnelAnswerParse = answerParse
-- before: his answer to the order the Admiral INTENDS (its plan); after: to what the order DID, and what it did not
local function representations(a, before, cb)
    if not (A.SendDirect and A.LoadCard) then if cb then cb(nil) end return end
    local did, undone = outcomeText(a, "your"), notDoneText(a, "your")
    if not before and did == "" then log("ANSWER " .. tostring(a.id) .. " not asked - the order took no effect"); if cb then cb(nil) end return end
    A.LoadCard(a.tok, function(card)
        card = type(card) == "table" and card or {}
        local prompt = "You are " .. title(a.from) .. " " .. tostring(a.n) .. ", an officer of the fleet of the Commander-in-Chief."
            .. ((card.persona and card.persona ~= "") and (" Who you are: " .. tostring(card.persona):sub(1, 300) .. ".") or "")
            .. ((A.KnowBreachBlock and A.KnowBreachBlock(card)) or "")
            .. (before and (" THE COMMANDER-IN-CHIEF INTENDS, BY ORDER AND WITHOUT A HEARING: you are to be " .. stepsText(a, "your") .. ".")
                or (" THE COMMANDER-IN-CHIEF HAS ORDERED, WITHOUT A HEARING, AND IT IS DONE: you are " .. did .. "."
                    .. ((undone ~= "") and (" Not done: " .. undone .. ".") or "")))
            .. " The cause given: " .. tostring(a.cause) .. "."
            .. (before and " The order is his to give; he asks for your answer before it takes effect." or " The order is his to give.")
            .. " Answer him in your own voice, as THIS officer would - accept it, protest it, explain yourself or ask for something; two to four"
            .. " sentences, no headings or lists. Answer ONLY with JSON: {\"reason\":\"one sentence: why you answer this way\",\"answer\":\"what you say to the Commander-in-Chief\"}"
        A.SendDirect({ { role = "system", content = prompt } }, { bg = true, max_tokens = A.PERSONNEL.ANSWER_TOKENS, response_format = { type = "json_object" }, cat = "conv" }, function(ok, reply)
            local ans = ok and answerParse(reply) or nil
            log("ANSWER " .. tostring(a.id) .. " " .. tostring(a.n) .. ": " .. (ans and ans:sub(1, 160) or ("none - " .. tostring(reply):sub(1, 120))))
            if cb then cb(ans) end
        end)
    end)
end
local function shipSend(a)
    local x, n = {}, 0
    local P = A._personnel
    -- nobody barred may take the helm (he is excluded by the cue himself too)
    local seeds = { [tostring(a.seed)] = true }
    for tok, b in pairs(P.bars or {}) do
        local bs = seedOf(tok)
        if not b.x and (tonumber(b.u) or 0) > day() and bs then seeds[bs] = true end
    end
    local list = {}
    for s in pairs(seeds) do list[#list + 1] = s end
    table.sort(list)
    for _, s in ipairs(list) do if n < 10 and s ~= "" and s ~= "nil" then n = n + 1; x["x" .. n] = s end end
    local q = { c = a.id, s = tostring(a.seed), id = tostring(a.shipId or ""), m = "take", n = n, ann = "0" }
    for k, v in pairs(x) do q[k] = v end
    a.steps.SHIP = "pending:" .. gsec()
    A._persVerified[a.id] = true   -- asked this session: its own answer comes (only a step pending since a save is read back)
    saveP()   -- the step is on record BEFORE the request leaves (4.10 step 6)
    pcall(function() AddUITriggeredEvent("ai_influence", "justice_ship", q) end)
    log("SHIP " .. a.id .. " asked: " .. tostring(a.shipId or "?") .. " seed " .. tostring(a.seed) .. ", " .. n .. " barred from the helm")
end
-- the D-6 ripple: his chain and the officers beside him (at most 12) feel a reduction without a hearing
local function rippleList(st, tok)
    local out, seen = {}, { [tok] = true }
    local function add(occ) if occ and occ.t and not seen[occ.t] and #out < A.PERSONNEL.RIPPLE_MAX then seen[occ.t] = true; out[#out + 1] = { t = occ.t, n = occ.n } end end
    if type(st) ~= "table" or not A.CorpsChainOf then return out end
    local c = A.CorpsChainOf(st, tok)
    if c then
        for _, x in ipairs(c.chain or {}) do add(x.occ) end
        for _, r in ipairs(A.CorpsReportsTo(st, c.billet)) do add(r.occ) end
        if c.superiorBillet then for _, r in ipairs(A.CorpsReportsTo(st, c.superiorBillet)) do add(r.occ) end end
    end
    return out
end
local function finishAct(a)
    if a.state == "closed" then return end
    for _, k in ipairs({ "RELIEVE", "REDUCE", "BAR", "SHIP" }) do
        local s = tostring(a.steps[k] or "")
        if s:find("^pending") or s:find("^waiting") then return end
    end
    a.state, a.closed = "closed", day()
    local o = rosterRow(a.tok)
    local he, his = "He", "his"
    if (o and o.female) or a.female then he, his = "She", "her" end
    local parts = {}
    local did = {}
    if a.steps.REDUCE == "ok" then did[#did + 1] = "is reduced to " .. title(a.reduceTo) end
    if a.relieved then did[#did + 1] = "is relieved of command of " .. tostring(a.relieved.scope) end
    if a.steps.SHIP == "ok" and a.shipRes then did[#did + 1] = "loses the helm of the " .. tostring(a.shipRes.ship) end
    local who = title(a.from) .. " " .. tostring(a.n)
    if #did == 0 and a.steps.BAR == "ok" then did[1] = "is barred from promotion and posting" end
    parts[#parts + 1] = "By order of the Commander-in-Chief, without a hearing: " .. who .. ((#did > 0) and (" " .. table.concat(did, ", and ")) or " - the order took no effect") .. "."
    if a.steps.REDUCE and a.steps.REDUCE ~= "ok" then parts[#parts + 1] = "The reduction was not recorded: " .. tostring(a.steps.REDUCE):gsub("^refused:", "") .. "." end
    if a.relieved then
        local st = A._corps
        local occ = type(st) == "table" and a.relieved.bid and st.seat[a.relieved.bid] or nil
        if occ and occ.t ~= a.tok then parts[#parts + 1] = tostring(a.relieved.scope) .. " is held ACTING by " .. tostring(occ.n) .. "."
        else parts[#parts + 1] = tostring(a.relieved.scope) .. " has no one to take it until you appoint one." end
    elseif a.relieve and a.steps.RELIEVE then
        parts[#parts + 1] = "No post was taken from " .. ((he == "She") and "her" or "him") .. ": " .. tostring(a.steps.RELIEVE):gsub("^%a+:", "") .. "."
    end
    if a.steps.SHIP == "ok" and a.shipRes then
        local s = a.shipRes
        local se = s.nseed and A._rankRegistry and A._rankRegistry[tokOf(s.nseed) or ""] or nil   -- his rank as recorded (a Lieutenant, by succession)
        parts[#parts + 1] = "Command of the " .. tostring(s.ship) .. " passes to " .. tostring(s.new) .. ", " .. ((se and title(se.r)) or "Lieutenant") .. ", from her crew"
            .. (((tonumber(s.subs) or 0) > 0) and ("; " .. s.subs .. " ship" .. ((tonumber(s.subs) == 1) and "" or "s") .. " remain under her - you decide whether they stay") or "") .. "."
        parts[#parts + 1] = (s.role == "gone") and (he .. " is not aboard her.") or (he .. " serves aboard the " .. tostring(s.ship) .. " as " .. tostring(s.role) .. " and holds no post.")
        local m = (tonumber(s.mand) or 0) + (tonumber(s.mandby) or 0)
        if m > 0 then parts[#parts + 1] = his:gsub("^%l", string.upper) .. " standing orders are cancelled: " .. m .. "." end
    elseif a.ship and tostring(a.steps.SHIP or ""):find("^failed") then
        parts[#parts + 1] = "The ship was not taken: " .. tostring(a.shipWhy or "the hand-over did not take place"):gsub("%.$", "") .. " - see the Orders of the Day."
    elseif a.ship and a.steps.SHIP == "none" then
        parts[#parts + 1] = "The ship was not taken: " .. tostring(a.shipWhy or "he holds no ship's helm") .. "."
    end
    if a.steps.BAR == "ok" then
        parts[#parts + 1] = he .. " stands barred from promotion and posting until service day " .. tostring(a.barUntil) .. " (a service day is one hour of play)."
    end
    parts[#parts + 1] = "Cause: " .. tostring(a.cause) .. "."
    -- review (law-ui 6): the title names what took effect - an order that did nothing says so
    local head = (a.relieved or a.steps.SHIP == "ok") and "RELIEVED OF COMMAND - " or ((a.steps.REDUCE == "ok") and "REDUCED IN RANK - ")
        or ((a.steps.BAR == "ok") and "BARRED - ") or "ORDER NOT CARRIED OUT - "
    comm(head .. tostring(a.n), table.concat(parts, " "), "high")
    a.commSent = true
    log("ORDER " .. a.id .. " closed: REDUCE=" .. tostring(a.steps.REDUCE) .. " RELIEVE=" .. tostring(a.steps.RELIEVE) .. " BAR=" .. tostring(a.steps.BAR) .. " SHIP=" .. tostring(a.steps.SHIP))
    rosterTouch(a.tok, { n = a.n, r = (a.steps.REDUCE == "ok") and a.reduceTo or a.from, act = a.id, t = gsec() })
    trimActs()
    saveP()
    -- his answer, after the order (the setting asked for none before it): his own words, on his record
    if not a.answered then
        a.answered = true
        representations(a, false, function(ans)
            if ans then a.answer = ans; fact(a.tok, a.id .. ":answer", "[my answer to the order] " .. ans, 10, "relationship"); saveP() end
        end)
    end
end
-- the order itself. spec = { tok, reduceTo, ship, relieve, bar, cause } | { act = id } (a heard order, carried out now)
-- -> ok, message (in-world)
function A.PersonnelOrder(spec)
    spec = type(spec) == "table" and spec or {}
    local okAll, miss = A.PersonnelEnsureAll()
    if not okAll then
        log("ORDER waits - records not read: " .. table.concat(miss or {}, ", "))
        return false, "The order waits for the Fleet's records."
    end
    local P, st = A._personnel, A._corps
    local a
    if spec.act then
        a = P.acts[tostring(spec.act)]
        if not (a and (a.state == "heard" or a.state == "hearing")) then return false, "That order is no longer waiting." end
        if a.state == "hearing" then
            -- review (engine-save 1): an answer asked for in an earlier session never comes, and one asked for now gets HEAR_WAIT
            if A._persAsked[a.id] and gsec() - (tonumber(a.hearAt) or 0) < A.PERSONNEL.HEAR_WAIT then return false, "His answer has not come yet." end
            a.state, a.answered = "heard", true
            log("ORDER " .. a.id .. " - his answer did not come; the order is given without it")
        end
    else
        local tok = tostring(spec.tok or "")
        local o = rosterRow(tok)
        local bid = st.by and st.by[tok] or nil
        local occ = bid and st.seat[bid] or nil
        -- review (engine-save 9): a man the order took off his helm is off the census - his name is on the personnel roster
        local pe = type(A._persRoster) == "table" and A._persRoster.roster[tok] or nil
        local name = (o and o.name) or (occ and occ.n) or (type(pe) == "table" and pe.n or nil)
        if not name then return false, "He is not on the roster." end
        if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o or tok) then return false, "This pilot serves as civilian crew." end
        if openActFor(tok) then return false, "An order on him is already under way." end
        local cause = CAUSE_BY[tostring(spec.cause or "")]
        local okCause = false
        for _, c in ipairs(admissible(tok, name)) do if cause and c.id == cause.id then okCause = true end end
        if not okCause then return false, "Give a cause the record supports." end
        local from = A.RankEffective(tok)
        local reduceTo = spec.reduceTo and tostring(spec.reduceTo) or nil
        if reduceTo and not (rankN(reduceTo) > 0 and rankN(reduceTo) < rankN(from)) then return false, "That is no reduction." end
        local bar = tonumber(spec.bar)
        if bar then
            local okB = false
            for _, x in ipairs(A.PERSONNEL.BARS) do if x == bar then okB = true end end
            if not okB then return false, "A bar is 6, 12, 24 or 48 service days." end
        end
        local relieve = spec.relieve and bid ~= nil or false
        -- review (law-ui 8): a bar, or a reduction below his seat, takes his post - the order says so, never silently
        if bid and A.PersonnelRelieveForced(bid, reduceTo, bar) then relieve = true end
        if not (reduceTo or spec.ship or relieve or bar) then return false, "The order does nothing yet - choose what it does." end
        local open = 0
        for _, x in pairs(P.acts) do if x.state ~= "closed" then open = open + 1 end end
        if open >= A.PERSONNEL.ACTS_OPEN then return false, "Too many orders are under way; let one finish first." end
        local entry = A._rankRegistry[tok]
        local id = "ord:" .. tok .. ":" .. gsec()
        a = { id = id, tok = tok, seed = tostring((o and o.seed) or seedOf(tok) or ""), n = clip(name, 32), v0 = (type(entry) == "table" and tonumber(entry.v)) or 0,
              from = from, reduceTo = reduceTo, ship = spec.ship and true or false, shipId = o and o.id or nil, relieve = relieve, relieveBid = relieve and bid or nil,
              relieveScope = relieve and A.CorpsLayout().byId[bid].scope or nil, bar = bar, cause = cause.text, by = "fleet", via = spec.via or "panel",
              d = day(), steps = {}, state = "open", female = o and o.female or nil, ripple = rippleList(st, tok) }
        P.acts[id] = a
        rosterTouch(tok, { n = name, r = from, act = id, t = gsec() })
        -- "Hear him before an order takes effect": his answer first; the Admiral then gives the order again
        local cfg = A.PersonnelCfg() or {}
        if cfg.hear then
            a.state, a.hearAt = "hearing", gsec()
            a.ripple = nil   -- read again when the order is given (his chain may move while he is heard)
            A._persAsked[id] = true
            saveP()
            log("ORDER " .. id .. " " .. a.n .. " - his answer is asked for before it takes effect: " .. stepsText(a))
            representations(a, true, function(ans)
                -- what he said is his (on his record) - but a late answer never reopens an order given or withdrawn meanwhile
                if ans then fact(tok, id .. ":answer", "[my answer to the order the Commander-in-Chief intended] " .. ans, 10, "relationship") end
                if a.state == "hearing" then
                    a.answer, a.answered, a.state = ans, true, "heard"
                elseif ans then
                    a.answer = a.answer or ans
                    log("ORDER " .. id .. " his answer came after the order was " .. (a.withdrawn and "withdrawn" or "given") .. " - on his record only")
                end
                saveP()
                if AIC_Hub_Menu and AIC_Hub_Menu.refresh then pcall(AIC_Hub_Menu.refresh) end
            end)
            return true, "His answer is asked for. The order waits for it - then give it again, or withdraw it."
        end
    end
    -- CARRIED OUT (4.10 steps 3-7) - in one protected run: a step that throws closes the order with what was done, and never
    -- leaves it open, blocking every order on him (review hardening)
    a.state = "open"
    local okRun, errRun = pcall(function()
    log("ORDER " .. a.id .. " " .. a.n .. " " .. tostring(a.from) .. "->" .. tostring(a.reduceTo or a.from) .. " ship=" .. tostring(a.ship and (a.shipId or "?") or "no")
        .. " relieve=" .. tostring(a.relieveBid or "no") .. " bar=" .. tostring(a.bar or "no") .. " cause=" .. tostring(a.cause) .. " by=fleet")
    if not a.ripple and a.reduceTo then a.ripple = rippleList(st, a.tok) end   -- a heard order: his chain as it stands now, before it moves
    -- 3 RELIEVE (his chain was read before it moves). Review (both, finding 1/2): the seat HE holds NOW - a heard order given
    -- later never relieves whoever took the seat he held when it was first given
    if a.relieve then
        local bidNow = st.by and st.by[a.tok] or nil
        if not bidNow then
            a.steps.RELIEVE = "none:he holds no post now"
        else
            if bidNow ~= a.relieveBid then
                log("ORDER " .. a.id .. " he holds " .. tostring(bidNow) .. " now, not " .. tostring(a.relieveBid) .. " - the order relieves him of the post he holds")
                a.relieveBid, a.relieveScope = bidNow, A.CorpsLayout().byId[bidNow].scope
            end
            local ok, text = A.PersonnelRelieve(bidNow, { why = a.cause, by = THE_ADMIRAL, kind = "relief", decision = a.id, quiet = true, tok = a.tok })
            a.steps.RELIEVE = ok and "ok" or ("failed:" .. tostring(text))
            if ok then a.relieved = { scope = a.relieveScope, text = text, bid = bidNow } end
        end
    end
    -- 4 REDUCE (versioned: refused if his record moved since the order was given), then the corps feels it
    if a.reduceTo then
        local ok, why = A.RankSet({ tok = a.tok, name = a.n, to = a.reduceTo, kind = "reduce", by = "fleet", authority = "order",
            how = "by order, without a hearing", decision = a.id, v0 = a.v0, w = a.cause, seat = "discipline" })
        a.steps.REDUCE = ok and "ok" or ("refused:" .. tostring(why))
        if ok then
            for _, p in ipairs(a.ripple or {}) do
                if A.ConfEvent then pcall(A.ConfEvent, p.t, "peer_reduced_order", a.id) end
                A.PersonnelCardWrite(p.t, { d = a.id .. ":ripple", trust = -2, facts = { { t = "[heard] " .. tostring(a.n) .. " was reduced to "
                    .. title(a.reduceTo) .. " by order of the Commander-in-Chief, without a hearing.", w = 6, c = "relationship" } } })
            end
            corpsLog(a.n, "reduced to " .. title(a.reduceTo) .. " by order, without a hearing; the corps marks it")
            log("RIPPLE " .. a.id .. ": " .. #(a.ripple or {}) .. " officer(s) of his chain and his peers")
        end
    end
    a.ripple = nil   -- read once; the order's record keeps no copy of the chain (G1-14)
    -- 5 BAR (post and promote)
    if a.bar then
        local P2 = A._personnel
        P2.bars[a.tok] = { u = day() + a.bar, n = clip(a.n, 32), why = clip(a.cause, 32) }   -- by: nil = the Admiral; post: nil = barred from posting too
        a.barUntil = day() + a.bar
        a.steps.BAR = "ok"
        if A.ConfEvent then pcall(A.ConfEvent, a.tok, "barred", a.id .. ":bar") end
        fact(a.tok, a.id .. ":bar", "[records] By order of the Commander-in-Chief I am barred from promotion and posting until service day " .. a.barUntil .. ".", 12)
        corpsLog(a.n, "barred from promotion and posting until service day " .. a.barUntil .. " (" .. a.cause .. ")")
        -- trim: bars that ran out or were lifted go first (they are on his record)
        while count(P2.bars) > A.PERSONNEL.BARS_MAX do
            local victim, vd
            for k, b in pairs(P2.bars) do if b.x and (not vd or (tonumber(b.xd) or 0) < vd) then victim, vd = k, tonumber(b.xd) or 0 end end
            if not victim then break end
            P2.bars[victim] = nil
        end
        A.PersonnelSeatCheck(a.tok, "discipline", { decision = a.id, w = a.cause })   -- still seated: a posting bar relieves him
    end
    if A.CorpsSave then A.CorpsSave() end
    -- 6 SHIP (asynchronous; only the read-back succeeds)
    if a.ship then
        if a.shipId or a.seed ~= "" then shipSend(a) else a.steps.SHIP, a.shipWhy = "none", "he holds no ship's helm" end
    end
    saveP()
    finishAct(a)   -- 7 one comm, once every step has resolved (now, or when the ship answers)
    end)
    if not okRun then
        log("ORDER " .. a.id .. " INTERRUPTED: " .. tostring(errRun))
        for _, k in ipairs({ "RELIEVE", "REDUCE", "BAR", "SHIP" }) do
            local planned = (k == "RELIEVE" and a.relieve) or (k == "REDUCE" and a.reduceTo) or (k == "BAR" and a.bar) or (k == "SHIP" and a.ship)
            if planned and a.steps[k] == nil then a.steps[k] = "failed:interrupted" end
        end
        a.ripple = nil
        local okF, errF = pcall(finishAct, a)
        if not okF then
            log("ORDER " .. a.id .. " could not be closed: " .. tostring(errF))
            if settled(a) then a.state, a.closed = "closed", day() end
        end
        pcall(saveP)
        return false, "The order was interrupted. Fleet Personnel has recorded what was done."
    end
    return true, "Ordered. " .. ((a.ship and tostring(a.steps.SHIP or ""):find("^pending")) and "The hand-over is made once no conversation is open." or "")
end
-- review (law-ui 8): a bar, or a reduction below the rank of his seat, takes his post -> "bar" | "reduce" | nil
function A.PersonnelRelieveForced(bid, reduceTo, bar)
    local b = (bid and A.CorpsLayout) and A.CorpsLayout().byId[bid] or nil
    if not b then return nil end
    if bar then return "bar" end
    if reduceTo and rankN(reduceTo) > 0 and rankN(reduceTo) < rankN(b.rank) then return "reduce" end
    return nil
end
-- review (both, finding 2): an order still waiting for his answer, or heard and not yet given, is withdrawn by the Admiral - closed,
-- on his record and in the corps log; nothing of it takes effect
function A.PersonnelWithdraw(id)
    if not ready() then return false, "The Fleet's records are not read yet." end
    local a = A._personnel.acts[tostring(id)]
    if not (a and (a.state == "hearing" or a.state == "heard")) then return false, "That order is no longer waiting." end
    a.state, a.closed, a.withdrawn, a.answered = "closed", day(), true, true
    a.ripple = nil
    fact(a.tok, a.id .. ":withdrawn", "[records] The Commander-in-Chief withdrew the order he intended on service day " .. tostring(a.d) .. " (" .. stepsText(a, "my") .. "); none of it took effect.", 10)
    corpsLog(a.n, "an order on him withdrawn by your order before it took effect")
    log("ORDER " .. a.id .. " WITHDRAWN by the Commander-in-Chief before it took effect")
    trimActs()
    saveP()
    return true, "Withdrawn. Nothing of it takes effect."
end
function A.PersonnelLiftBar(tok)
    local P = A._personnel
    local b = type(P) == "table" and P.bars[tostring(tok)] or nil
    if not (b and not b.x and (tonumber(b.u) or 0) > day()) then return false, "He is not barred." end
    local dec = "lift:" .. tostring(tok) .. ":" .. gsec()
    b.x, b.xd, b.xby = "lifted", day(), "fleet"
    if A.ConfEvent then pcall(A.ConfEvent, tok, "bar_lifted", dec) end
    fact(tok, dec, "[records] The Commander-in-Chief lifted my bar from promotion and posting on service day " .. day() .. ".", 11)
    corpsLog(b.n, "CAREER bar from promotion and posting lifted by your order")
    comm("BAR LIFTED - " .. tostring(b.n), "By order of the Commander-in-Chief, " .. tostring(b.n) .. " is no longer barred from promotion and posting.", "normal")
    log("BAR LIFTED " .. tostring(tok) .. " " .. tostring(b.n) .. " d=" .. dec)
    saveP()
    return true, tostring(b.n) .. " is no longer barred."
end

-- ---------------------------------------------------------------- MD answers
local function params(p)
    local f = {}
    for k, v in tostring(p or ""):gmatch("([%w_]+)=([^|]*)") do f[k] = v end
    return f
end
-- the hand-over answered (Justice_ship / Justice_ship_watch). Idempotent: an answer for a step already settled changes nothing
-- (a late ok=1 after a failure upgrades it, and says so)
function A.PersonnelOnShip(p)
    local f = params(p)
    local c = tostring(f.c or "")
    if c:sub(1, 4) ~= "ord:" then return end
    if not ready() then A.PersonnelEnsure(function() A.PersonnelOnShip(p) end) return end
    local a = A._personnel.acts[c]
    if not a then log("SHIP " .. c .. " answer for an order not on record - ignored") return end
    if f.ok == "1" then
        if a.steps.SHIP == "ok" then log("SHIP " .. c .. " ok again - already applied, nothing changes") return end
        local late = tostring(a.steps.SHIP or ""):find("^failed") ~= nil
        a.steps.SHIP = "ok"
        a.shipRes = { ship = f.ship, id = f.id, new = f.new, nseed = f.nseed, role = f.role, mand = f.mand, mandby = f.mandby, subs = tonumber(f.subs) or 0 }
        log("SHIP " .. c .. " ok new=" .. tostring(f.new) .. " (" .. tostring(f.nseed) .. ") old now " .. tostring(f.role) .. (late and " - late success" or ""))
        -- the successor: a Lieutenant on record, holding the helm by succession (only where no rank is recorded for him)
        local ntok = tokOf(f.nseed)
        if ntok then
            local okS, whyS = A.RankSet({ tok = ntok, name = f.new, to = "lieutenant", kind = "succession", by = "fleet", authority = "regulations",
                how = "succession", decision = c .. ":succ", v0 = 0, sc = f.id, shipName = f.ship })
            if not okS then log("SHIP " .. c .. " successor " .. tostring(f.new) .. " keeps his recorded rank (" .. tostring(whyS) .. ")") end
            if A.ConfEvent then pcall(A.ConfEvent, ntok, "succession", c .. ":succ") end
        end
        -- tk: his helm was taken (the day) - the RESTORED watch lives on the roster, not on the order (review law-ui 9: it stopped
        -- when the order left the store)
        rosterTouch(a.tok, { n = a.n, where = { st = (f.role == "gone") and "gone" or "crew", ship = clip(f.ship, 32), id = f.id, role = f.role, t = gsec() }, t = gsec(), tk = day() })
        do local re = A._persRoster and A._persRoster.roster[a.tok]; if re then re.rs, re.rsn = nil, nil end end
        fact(a.tok, c .. ":ship", "[records] By order of the Commander-in-Chief I lost the helm of the " .. tostring(f.ship) .. "; " .. tostring(f.new)
            .. " commands her now" .. ((f.role ~= "gone") and (", and I serve aboard as " .. tostring(f.role)) or "") .. ".", 12)
        if (tonumber(f.subs) or 0) > 0 then a.shipLine = "open" else a.shipLine = nil end
        pcall(function() AddUITriggeredEvent("ai_influence", "corps_scope", {}) end)   -- the census sees the new captain
        if a.commSent then
            comm("SHIP TAKEN - " .. tostring(f.ship), "By your order " .. tostring(f.new) .. " now holds the helm of the " .. tostring(f.ship) .. "; "
                .. tostring(a.n) .. ((f.role ~= "gone") and (" serves aboard as " .. tostring(f.role)) or " is not aboard her") .. ".", "normal")
        end
        saveP()
        finishAct(a)
    else
        if a.steps.SHIP == "ok" then log("SHIP " .. c .. " ok=0 (" .. tostring(f.why) .. ") after a success - the success stands") return end
        local why = tostring(f.why or "refused")
        if why == "critical" and (tonumber(a.critRetries) or 0) < A.PERSONNEL.CRIT_RETRIES then
            a.critRetries = (tonumber(a.critRetries) or 0) + 1
            a.steps.SHIP, a.critAt = "waiting:critical", gsec()
            log("SHIP " .. c .. " the ship is in a critical manoeuvre - asked again at the next census (" .. a.critRetries .. "/" .. A.PERSONNEL.CRIT_RETRIES .. ")")
            if a.critRetries == 1 then comm("HAND-OVER WAITS - " .. tostring(a.n), "The ship is in a critical manoeuvre; the hand-over waits.", "normal") end
            saveP()
            return
        end
        a.steps.SHIP = "failed:" .. why
        a.shipWhy = tostring(f.text or why)
        a.shipLine = "failed"
        log("SHIP " .. c .. " NOT TAKEN why=" .. why .. " - " .. tostring(f.text or ""))
        if a.commSent then comm("SHIP NOT TAKEN - " .. tostring(a.n), "The ship was not taken: " .. a.shipWhy .. ". See the Orders of the Day.", "high") end
        saveP()
        finishAct(a)
    end
end
-- after a load: who holds the helm now (Justice_ship_verify) - the hand-over finished, still queued, or never made
function A.PersonnelOnVerify(p)
    local f = params(p)
    local c = tostring(f.c or "")
    if not ready() then A.PersonnelEnsure(function() A.PersonnelOnVerify(p) end) return end
    local a = A._personnel.acts[c]
    if not (a and tostring(a.steps.SHIP or ""):find("^pending")) then return end
    log("SHIP " .. c .. " verify: found=" .. tostring(f.found) .. " queued=" .. tostring(f.queued) .. " pilot=" .. tostring(f.pilot) .. " (" .. tostring(f.new) .. ")")
    if f.queued == "1" then return end   -- the watch still holds it: its own answer will come
    -- review (engine-save 7): ok=1 only on THIS order's hand-over - the watch's record of it (done, its successor's seed), never
    -- "someone else is at the helm"
    if f.done == "1" and (f.dseed or "") ~= "" then
        log("SHIP " .. c .. " verified after the load: this order's hand-over was made (" .. tostring(f.dname) .. ")")
        A.PersonnelOnShip("ok=1|c=" .. c .. "|id=" .. tostring(f.id) .. "|ship=" .. tostring(f.ship) .. "|seed=" .. tostring(a.seed) .. "|nseed=" .. tostring(f.dseed)
            .. "|new=" .. tostring((f.pilot == f.dseed) and f.new or f.dname) .. "|role=" .. tostring(f.role) .. "|mand=0|mandby=0|subs=" .. tostring(f.subs))
    elseif f.found ~= "1" then
        A.PersonnelOnShip("ok=0|c=" .. c .. "|why=lost|text=The ship was lost before the hand-over.")
    elseif f.pilot ~= "" and f.pilot ~= tostring(a.seed) then
        A.PersonnelOnShip("ok=0|c=" .. c .. "|why=moved|text=" .. tostring(f.new) .. " holds the helm of the " .. tostring(f.ship) .. ", but not by this order's hand-over.")
    elseif f.pilot == tostring(a.seed) then
        A.PersonnelOnShip("ok=0|c=" .. c .. "|why=notdone|text=The hand-over was not made before the game was saved; he still holds the helm.")
    else
        A.PersonnelOnShip("ok=0|c=" .. c .. "|why=nopilot|text=The ship is without a captain: the hand-over failed.")
    end
end
function A.PersonnelOnRelease(p)
    local f = params(p)
    local c = tostring(f.c or "")
    -- review (engine-save 8): an answer before the records are read waits for them (it was dropped, and "releasing" stuck)
    if not ready() then A.PersonnelEnsure(function() A.PersonnelOnRelease(p) end) return end
    local a = A._personnel.acts[c]
    if not a then return end
    a.shipLine, a.released = "released", tonumber(f.n) or 0
    local ship = (a.shipRes and a.shipRes.ship) or f.ship
    log("RELEASE " .. c .. " " .. tostring(f.id) .. ": remove_object_commander x" .. tostring(f.n) .. ((tonumber(f.fail) or 0) > 0 and (", " .. f.fail .. " would not release") or ""))
    if f.found ~= "1" then
        comm("SHIPS NOT RELEASED - " .. tostring(ship), "The " .. tostring(ship) .. " is no longer yours; nothing was released.", "normal")
    elseif (tonumber(f.n) or 0) == 0 then
        comm("SHIPS RELEASED - " .. tostring(ship), "No ship was still under the " .. tostring(ship) .. ".", "normal")
    else
        comm("SHIPS RELEASED - " .. tostring(ship), "By your order " .. f.n .. " ship" .. ((f.n == "1") and "" or "s") .. " that served under the " .. tostring(ship)
            .. " " .. ((f.n == "1") and "is" or "are") .. " released from her: " .. tostring(f.names) .. ". They hold where they are, under no commander."
            .. (((tonumber(f.fail) or 0) > 0) and (" " .. f.fail .. " would not release.") or ""), "normal")
    end
    saveP()
end
-- the personnel roster's own question to the engine (tag=pers): where is he, and does he hold a post again
function A.PersonnelOnWhere(p)
    if not (ready() and A.WhereParse) then return end
    if (tostring(p or ""):match("^tag=([^|]*)|") or "") ~= "pers" then return end
    local found = A.WhereParse(p)
    local R = A._persRoster
    for tok, e in pairs(R.roster) do
        local sd = seedOf(tok)
        local f = sd and found[sd]
        if f then
            e.where = { st = f.st, ship = clip(f.where, 32), id = f.id, role = f.role, sec = clip(f.sec, 24), t = gsec() }
            if f.st == "post" and e.tk and not e.rs then
                e.rs = day()   -- where he holds it is e.where (G1-14: no second copy)
                log("RESTORED " .. tostring(e.n) .. " is at a post again: " .. tostring(f.where) .. " " .. tostring(f.id))
            end
        end
    end
    saveR(); saveP()
end

-- ---------------------------------------------------------------- the Orders of the Day (10)
function A.PersonnelOrdersLines(st, officers, ctx)
    local out = {}
    if not ready() then return out end
    local ids = {}
    for id in pairs(A._personnel.acts) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local a = A._personnel.acts[id]
        if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(a.tok)) then
            if a.shipLine == "failed" then
                out[#out + 1] = { kind = "SHIP NOT TAKEN", color = "bad", icon = "aic_corps_ord_missing", pri = 1, token = a.tok,
                    text = tostring(a.n) .. "'s ship was not taken: " .. tostring(a.shipWhy or "the hand-over did not take place") .. ".",
                    act = { { label = "RETRY", act = "pers_retry", arg = id }, { label = "FILE", act = "pers_file", arg = id } } }
            elseif a.shipLine == "open" and a.shipRes and (tonumber(a.shipRes.subs) or 0) > 0 then
                local s = a.shipRes
                out[#out + 1] = { kind = "SHIPS UNDER A LIEUTENANT", color = "npc", icon = "aic_corps_ord_confirm", pri = 3,
                    text = tostring(s.new) .. " holds the " .. tostring(s.ship) .. " as Lieutenant with " .. s.subs .. " ship" .. ((s.subs == 1) and "" or "s")
                        .. " still under her. Release them, or keep them under her?",
                    act = { { label = "RELEASE", act = "pers_release", arg = id, two = true }, { label = "KEEP", act = "pers_keep", arg = id } } }
            end
        end
    end
    -- RESTORED, from the personnel roster: a man whose helm the Admiral took holds a post again (however many orders came since)
    local toks = {}
    for tok in pairs(A._persRoster.roster) do toks[#toks + 1] = tok end
    table.sort(toks)
    for _, tok in ipairs(toks) do
        local e = A._persRoster.roster[tok]
        if e.tk and e.rs and not e.rsn then
            if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok)) then
                local barred, u = A.PersonnelBarred(tok, "post", { read = true })
                local w = type(e.where) == "table" and e.where or {}
                out[#out + 1] = { kind = "RESTORED", color = "bad", icon = "aic_corps_ord_missing", pri = 1, token = tok,
                    text = tostring(e.n) .. " holds a post again - " .. tostring(w.ship or "?") .. ((w.id and w.id ~= "") and (" " .. w.id) or "")
                        .. (barred and (", though barred from posting until service day " .. tostring(u)) or "") .. ".",
                    act = { { label = "NOTED", act = "pers_noted", arg = tok } } }
            end
        end
    end
    if A.ClearanceReviewOrdersLines then -- CODEX CL3: existing Orders of the Day renderer, no new layout.
        for _, row in ipairs(A.ClearanceReviewOrdersLines(st, officers, ctx)) do out[#out + 1] = row end
    end
    return out
end
function A.PersonnelOrderAct(act)
    if type(act) ~= "table" or not ready() then return false, "The Fleet's records are not read yet." end
    if ({pers_clear_review=true,pers_clear_relieve=true,pers_clear_keep=true})[act.act] then -- CODEX CL3
        if A.ClearanceReviewOrderAct then return A.ClearanceReviewOrderAct(act) end
        return false, "Clearance reviews are unavailable."
    end
    if tostring(act.act) == "pers_noted" then
        local e = A._persRoster.roster[tostring(act.arg)]
        if not e then return false, "He is no longer on the roster." end
        e.rsn = true; saveR()
        log("ORDERS noted RESTORED " .. tostring(act.arg))
        return true, "Noted."
    end
    local a = A._personnel.acts[tostring(act.arg)]
    if not a then return false, "That order is no longer on record." end
    local what = tostring(act.act):gsub("^pers_", "")
    log("ORDERS " .. what .. " " .. a.id)
    if what == "retry" then
        if a.steps.SHIP == "ok" then return false, "The ship was already taken." end
        a.shipLine = "retrying"   -- review (engine-save 3): never trimmable while the hand-over asked again is in flight
        shipSend(a)
        return true, "The hand-over is asked for again."
    elseif what == "file" then
        a.shipLine = "filed"; saveP()
        return true, "Filed. " .. tostring(a.n) .. " keeps the helm."
    elseif what == "release" then
        if not (a.shipRes and a.shipRes.id) then return false, "The ship is not known." end
        a.shipLine = "releasing"; saveP()
        pcall(function() AddUITriggeredEvent("ai_influence", "justice_release", { c = a.id, id = tostring(a.shipRes.id) }) end)
        return true, "The ships under the " .. tostring(a.shipRes.ship) .. " are being released."
    elseif what == "keep" then
        a.shipLine = "kept"; saveP()
        corpsLog(a.shipRes and a.shipRes.new or a.n, "CAREER keeps the ships under the " .. tostring(a.shipRes and a.shipRes.ship or "ship") .. " by your order")
        return true, "They stay under her."
    end
    return false, "Not done."
end

-- ---------------------------------------------------------------- the census tick (bars that run out, RESTORED, retries, reload)
A._persVerified = A._persVerified or {}
function A.PersonnelTick()
    if not ready() then return end
    local P, R = A._personnel, A._persRoster
    local now = day()
    local changed = false
    -- bars that ran out: on his record, and in the corps log (CAREER)
    for tok, b in pairs(P.bars) do
        if not b.x and (tonumber(b.u) or 0) <= now then
            b.x, b.xd = "ran out", now
            changed = true
            fact(tok, "barend:" .. tok .. ":" .. tostring(b.u), "[records] My bar from promotion and posting has run out (service day " .. tostring(b.u) .. ").", 9)
            corpsLog(b.n, "CAREER bar from promotion and posting ran out")
            log("BAR ran out " .. tostring(tok) .. " " .. tostring(b.n) .. " (service day " .. tostring(b.u) .. ")")
        end
    end
    -- RESTORED: only after the ship WAS taken (SHIP == ok) and he holds a helm again (EC13) - a captain whose ship was never
    -- taken is not "restored"
    local onCensus = {}
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do onCensus[o.token] = o end
    local ask = {}
    local rchanged = false
    for tok, e in pairs(R.roster) do   -- the watch lives on the roster (review law-ui 9): it outlives the order
        if e.tk and not e.rs then
            local o = onCensus[tok]
            if o then
                e.rs, rchanged = now, true
                e.where = { st = "post", ship = clip(o.ship, 32), id = o.id, sec = clip(o.sector, 24), t = gsec() }
                log("RESTORED " .. tostring(e.n) .. " holds the helm of the " .. tostring(o.ship) .. " " .. tostring(o.id) .. " again")
            elseif #ask < A.PERSONNEL.WHERE_MAX and seedOf(tok) then
                ask[#ask + 1] = seedOf(tok)
            end
        end
    end
    if rchanged then saveR() end
    for id, a in pairs(P.acts) do
        -- "Hear him before an order takes effect": an answer asked for in an earlier session, or overdue, is not waited for
        if a.state == "hearing" and (not A._persAsked[id] or gsec() - (tonumber(a.hearAt) or 0) >= A.PERSONNEL.HEAR_WAIT) then
            a.state, a.answered, changed = "heard", true, true
            log("ORDER " .. id .. " - his answer did not come; the order waits to be given or withdrawn")
        end
        -- a hand-over that waited for a critical manoeuvre is asked again (3 times)
        if a.steps and a.steps.SHIP == "waiting:critical" and gsec() - (tonumber(a.critAt) or -1e9) >= 60 then a.critAt = gsec(); shipSend(a); changed = true end
        -- after a load: a ship step still pending is read back
        if a.steps and tostring(a.steps.SHIP or ""):find("^pending") and not A._persVerified[id] then
            A._persVerified[id] = true
            pcall(function() AddUITriggeredEvent("ai_influence", "justice_verify", { c = id, id = tostring(a.shipId or ""), s = tostring(a.seed or "") }) end)
            log("SHIP " .. id .. " pending since the save - reading the helm back")
        end
    end
    if trimActs() then changed = true end   -- closed orders past 24 service days (or past 4) leave, their summary on his record
    if #ask > 0 and gsec() - (tonumber(A._persWhereAt) or -1e9) >= 120 then   -- the CORPS tab asks for a census every 10 s: ask the engine at most every 2 min
        A._persWhereAt = gsec()
        local q = { n = #ask, tag = "pers" }
        for i, s in ipairs(ask) do q["s" .. i] = s end
        pcall(function() AddUITriggeredEvent("ai_influence", "corps_whereabouts", q) end)
    end
    if pendPrune() > 0 then changed = true end
    if changed then saveP() end
end

-- ---------------------------------------------------------------- the DISCIPLINE panel (the officer's file, CorpsRosterDraw)
local function rankOpts(cur)
    local out = { { id = "none", text = "NO REDUCTION" } }
    for _, k in ipairs(A.CORPS_RANKS or {}) do
        if rankN(k) > 0 and rankN(k) < rankN(cur) then out[#out + 1] = { id = k, text = string.upper(title(k)) } end
    end
    return out
end
function A.PersonnelDisciplineDraw(dt, o, k)
    if A.CorpsOutsideNavy and A.CorpsOutsideNavy(o) then return end
    local K, TOK, hub = k.K, k.TOK, k.hub
    local ui = A._corpsUI or {}
    A._corpsUI = ui
    if type(ui.disc) ~= "table" or ui.disc.tok ~= o.token then ui.disc = { tok = o.token } end
    local D = ui.disc
    local tok = o.token
    local function refresh() if hub and hub.refresh then hub.refresh() end end
    local hr = dt:addRow(true, { bgColor = TOK.header })
    hr[1]:setColSpan(2):createButton({ active = true, bgColor = TOK.header })
        :setText((D.open and "[-] " or "[+] ") .. "DISCIPLINE", { halign = "left", color = TOK.heading, fontsize = K.font(11) })
    hr[1].handlers.onClick = function() D.open, D.arm, D.msg = not D.open, nil, nil; refresh() end
    if not ready() then k.dline(dt, "Reading the Fleet's personnel records...", TOK.dim); A.PersonnelEnsure(); return end
    local P = A._personnel
    local b = P.bars[tok]
    local barred, u, bwhy = A.PersonnelBarred(tok, "post", { read = true })
    if barred then k.dline(dt, "Barred from promotion and posting until service day " .. tostring(u) .. " - " .. tostring(bwhy) .. ".", TOK.bad)
    elseif type(b) == "table" and b.x then k.dline(dt, "A bar from promotion and posting " .. ((b.x == "lifted") and "was lifted" or "ran out") .. " on service day " .. tostring(b.xd) .. ".", TOK.dim) end
    local a = openActFor(tok)
    if a then
        local st = (a.state == "hearing" and "his answer is asked for") or (a.state == "heard" and "his answer is in - give the order again to carry it out")
            or (tostring(a.steps.SHIP or ""):find("^pending") and "the hand-over of his ship is under way") or (tostring(a.steps.SHIP or ""):find("^waiting") and "the hand-over waits")
            or "under way"
        k.dline(dt, "Order of service day " .. tostring(a.d) .. ": " .. stepsText(a) .. " - " .. st .. ".", TOK.npc)
        if a.answer then k.dline(dt, "His answer: \"" .. K.ascii(a.answer) .. "\"", TOK.value) end
    end
    if not D.open then return end
    local cfg = A.PersonnelCfg() or { bar = A.PERSONNEL.BAR_DEFAULT }
    local cur = (A.RankEffective and A.RankEffective(tok)) or k.rank or "lieutenant"
    local bid = k.bid
    local causes = admissible(tok, o.name)
    -- review (law-ui 12): no cause is chosen for him - the Admiral gives one, or the order cannot be given
    local causeOk = false
    for _, c in ipairs(causes) do if c.id == D.cause then causeOk = true end end
    if not causeOk then D.cause = nil end
    -- live 2026-10-27 (Xiaowen Jackson, reduced Commodore -> Lieutenant, then a second order to take the Aegis): the first
    -- order's "reduce to Lieutenant" stayed in the plan, hidden (REDUCE TO showed "-"), and refused the whole second order
    -- ("That is no reduction"). A reduction that is no longer below his rank is no part of the plan.
    if D.reduce and not (rankN(D.reduce) > 0 and rankN(D.reduce) < rankN(cur)) then D.reduce = nil end
    -- NOT IN COMMAND (off his helm): there is no helm to take (review engine-save 9)
    local crew = o.crew == true
    if crew then D.ship = nil end
    -- an order on him under way, waiting for his answer or heard: ITS plan stands - the controls show, they do not change it
    -- (review law-ui 2: they were editable and ignored)
    local lock = a ~= nil
    -- THE PRESET: reduce to Lieutenant, take his ship, out of the chain (bar 24)
    local pr = dt:addRow(true, {})
    -- live 2026-10-27 (Ga t'Plt, a Lieutenant at the helm of the Eclipse with no post): the preset was grey because there was
    -- nothing to reduce and no post to take - yet his ship and the bar were the whole of the order. A helm to take is enough.
    pr[1]:setColSpan(2):createButton({ active = (not lock) and (rankN(cur) > 1 or bid ~= nil or not crew), bgColor = TOK.btn })
        :setText("REDUCE TO LIEUTENANT, TAKE THE SHIP, OUT OF THE CHAIN (BAR " .. tostring(cfg.bar) .. ")", { halign = "center", color = TOK.value, fontsize = K.font(9) })
    pr[1].handlers.onClick = function()
        if lock then return end
        D.reduce = (rankN(cur) > 1) and "lieutenant" or nil
        D.ship, D.relieve, D.bar, D.arm, D.msg = (not crew) or nil, bid ~= nil, cfg.bar, nil, nil
        refresh()
    end
    -- REDUCE TO
    local rr = dt:addRow(true, {})
    rr[1]:createText("Reduce to", { color = TOK.label })
    local ro = rankOpts(cur)
    for _, x in ipairs(ro) do x.icon, x.displayremoveoption = "", false end
    rr[2]:createDropDown(ro, { active = not lock, height = Helper and Helper.standardButtonHeight or 33, startOption = D.reduce or "none" })
    rr[2].handlers.onDropDownConfirmed = function(_, id) if lock then return end; D.reduce = (id ~= "none") and id or nil; D.arm = nil; refresh() end
    -- TAKE HIS SHIP / RELIEVE OF POST (review law-ui 8: a bar, or a reduction below his seat, takes his post - shown, not hidden)
    local forced = bid and A.PersonnelRelieveForced(bid, D.reduce, D.bar) or nil
    local tr = dt:addRow(true, {})
    if crew then
        tr[1]:createText("No helm to take", { color = TOK.dim, halign = "center" })
    else
        tr[1]:createButton({ active = not lock, bgColor = D.ship and TOK.sel or TOK.btn }):setText("TAKE THE SHIP: " .. (D.ship and "YES" or "NO"), { halign = "center", color = TOK.value, fontsize = K.font(9) })
        tr[1].handlers.onClick = function() if lock then return end; D.ship, D.arm = not D.ship, nil; refresh() end
    end
    if bid and forced then
        tr[2]:createButton({ active = false, bgColor = TOK.sel }):setText("RELIEVE OF POST: YES (THE " .. ((forced == "bar") and "BAR" or "REDUCTION") .. " TAKES IT)",
            { halign = "center", color = TOK.value, fontsize = K.font(9) })
    elseif bid then
        tr[2]:createButton({ active = not lock, bgColor = D.relieve and TOK.sel or TOK.btn }):setText("RELIEVE OF POST: " .. (D.relieve and "YES" or "NO"), { halign = "center", color = TOK.value, fontsize = K.font(9) })
        tr[2].handlers.onClick = function() if lock then return end; D.relieve, D.arm = not D.relieve, nil; refresh() end
    else
        tr[2]:createText("Holds no post", { color = TOK.dim, halign = "center" })
    end
    -- BAR
    local br = dt:addRow(true, {})
    br[1]:createText("Bar from promotion and posting", { color = TOK.label })
    local bo = { { id = "0", text = "NONE", icon = "", displayremoveoption = false } }
    for _, x in ipairs(A.PERSONNEL.BARS) do bo[#bo + 1] = { id = tostring(x), text = x .. " SERVICE DAYS", icon = "", displayremoveoption = false } end
    br[2]:createDropDown(bo, { active = not lock, height = Helper and Helper.standardButtonHeight or 33, startOption = tostring(D.bar or 0) })
    br[2].handlers.onDropDownConfirmed = function(_, id) if lock then return end; local n = tonumber(id) or 0; D.bar = (n > 0) and n or nil; D.arm = nil; refresh() end
    -- CAUSE (a fixed list; breach of trust only when it is known, a board's finding only when one is on record) - none until chosen
    local cr = dt:addRow(true, {})
    cr[1]:createText("Cause", { color = TOK.label })
    local co = { { id = "", text = "CHOOSE A CAUSE", icon = "", displayremoveoption = false } }
    for _, c in ipairs(causes) do co[#co + 1] = { id = c.id, text = string.upper(c.text), icon = "", displayremoveoption = false } end
    cr[2]:createDropDown(co, { active = not lock, height = Helper and Helper.standardButtonHeight or 33, startOption = D.cause or "" })
    cr[2].handlers.onDropDownConfirmed = function(_, id) if lock then return end; D.cause = (id ~= "" and CAUSE_BY[id]) and id or nil; D.arm = nil; refresh() end
    -- the order in words
    local plan = { reduceTo = D.reduce, relieve = (D.relieve or forced ~= nil) and bid ~= nil, relieveScope = bid and A.CorpsLayout().byId[bid].scope or nil, ship = D.ship and not crew, bar = D.bar }
    local words = stepsText(plan)
    local heard = a and a.state == "heard"
    if heard then
        k.dline(dt, "His answer is in. Give the order to carry it out, or withdraw it: " .. stepsText(a) .. ".", TOK.npc)
    elseif a and a.state == "hearing" then
        k.dline(dt, "His answer is asked for. The order waits for it - or withdraw it.", TOK.dim)
    elseif lock then
        k.dline(dt, "An order on him is under way; a new one waits until it is done.", TOK.dim)
    elseif words ~= "" then
        k.dline(dt, "By order of the Commander-in-Chief, without a hearing: " .. words .. ". Cause: " .. tostring(CAUSE_BY[D.cause or ""] and CAUSE_BY[D.cause].text or "none given")
            .. "." .. (cfg.hear and " He is heard first." or "") .. " (A service day is one hour of play.)", TOK.label)
    else
        k.dline(dt, "Choose what the order does.", TOK.dim)
    end
    -- ORDER (two presses) and LIFT BAR (two presses)
    local orow = dt:addRow(true, {})
    local can = heard or (words ~= "" and D.cause ~= nil and not a)
    local armed = D.arm == "order"
    orow[1]:createButton({ active = can, bgColor = armed and TOK.bad or TOK.btn })
        :setText(armed and "CONFIRM THE ORDER?" or "ORDER", { halign = "center", color = TOK.value, fontsize = K.font(9) })
    orow[1].handlers.onClick = function()
        if not can then return end
        if not armed then D.arm = "order"; refresh(); return end
        D.arm = nil
        local okC, r1, r2 = pcall(function()
            if heard then return A.PersonnelOrder({ act = a.id }) end
            return A.PersonnelOrder({ tok = tok, reduceTo = D.reduce, ship = D.ship and not crew, relieve = D.relieve, bar = D.bar, cause = D.cause, via = "panel" })
        end)
        local ok, msg = r1, r2
        if not okC then log("ORDER from his file failed: " .. tostring(r1)); ok, msg = false, "The order could not be given." end
        D.msg, D.bad = msg, not ok
        -- a given order is done with: its plan does not carry over into the next one (live 2026-10-27, Xiaowen Jackson) - except an
        -- order waiting on his answer ("Hear him"), whose plan the controls go on showing (review law-ui 2)
        local w, wid = nil, nil
        if ok and A.PersonnelOpenAct then w, wid = A.PersonnelOpenAct(tok) end
        if ok and not (w and (w.state == "hearing" or w.state == "heard")) then D.reduce, D.ship, D.relieve, D.bar, D.cause = nil, nil, nil, nil, nil end
        -- an order still under way (his ship's hand-over): its message is replaced by what it did once it closes (live 2026-10-27:
        -- "Ordered. The hand-over is made once no conversation is open." stayed after the hand-over failed - no one aboard)
        D.msgAct = (ok and w and w.state == "open") and wid or nil
        refresh()
    end
    if barred then
        local larm = D.arm == "lift"
        orow[2]:createButton({ active = true, bgColor = larm and TOK.bad or TOK.btn }):setText(larm and "LIFT THE BAR?" or "LIFT BAR", { halign = "center", color = TOK.value, fontsize = K.font(9) })
        orow[2].handlers.onClick = function()
            if not larm then D.arm = "lift"; refresh(); return end
            D.arm = nil
            local ok, msg = A.PersonnelLiftBar(tok)
            D.msg, D.bad = msg, not ok
            refresh()
        end
    else
        orow[2]:createText(" ", { color = TOK.dim })
    end
    -- WITHDRAW (two presses): an order waiting for his answer, or heard, is the Admiral's to take back (review, both: finding 2)
    if a and (a.state == "heard" or a.state == "hearing") then
        local wrow = dt:addRow(true, {})
        local warm = D.arm == "withdraw"
        wrow[1]:setColSpan(2):createButton({ active = true, bgColor = warm and TOK.bad or TOK.btn })
            :setText(warm and "WITHDRAW THE ORDER?" or "WITHDRAW THE ORDER", { halign = "center", color = TOK.value, fontsize = K.font(9) })
        wrow[1].handlers.onClick = function()
            if not warm then D.arm = "withdraw"; refresh(); return end
            D.arm = nil
            local ok, msg = A.PersonnelWithdraw(a.id)
            D.msg, D.bad = msg, not ok
            refresh()
        end
    end
    if D.msgAct then
        local ma = type(A._personnel) == "table" and A._personnel.acts and A._personnel.acts[D.msgAct] or nil
        if not ma or ma.state == "closed" then
            if ma then
                local done, nd = outcomeText(ma), notDoneText(ma)
                D.msg = "Carried out: " .. ((done ~= "") and done or "nothing") .. "." .. ((nd ~= "") and (" Not done: " .. nd .. ".") or "")
                D.bad = nd ~= ""
            end
            D.msgAct = nil
        end
    end
    if D.msg then k.dline(dt, tostring(D.msg), D.bad and TOK.bad or TOK.good) end
end

-- ---------------------------------------------------------------- live
if RegisterEvent then
    RegisterEvent("AIChat.justice_ship", function(_, p) local ok, e = pcall(A.PersonnelOnShip, p); if not ok then log("ship answer failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.justice_verify", function(_, p) local ok, e = pcall(A.PersonnelOnVerify, p); if not ok then log("verify answer failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.justice_release", function(_, p) local ok, e = pcall(A.PersonnelOnRelease, p); if not ok then log("release answer failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.corps_whereabouts", function(_, p) pcall(A.PersonnelOnWhere, p) end)
    RegisterEvent("AIChat.corps_officers", function() local ok, e = pcall(A.PersonnelTick); if not ok then log("tick failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.poll", function()
        if A._persRepair then pcall(repairNow) end
        if A._persFlushAtLoad and ready() then A._persFlushAtLoad = nil; pcall(A.PersonnelPendingFlush) end
        if A._persPendDirty and ready() then A._persPendDirty = nil; pcall(pendStore); pcall(saveP) end   -- entries written since: out of the save
    end)
end
-- #781 each store is read before it is ever written (the read starts here, at load)
if A.GuardStore then
    A.GuardStore(TOKEN, saveP, A.PersonnelHydrateP)
    A.GuardStore(TOKEN_R, saveR, A.PersonnelHydrateR)
else
    A.PersonnelEnsure()
end
log("aic_personnel.lua loaded")
