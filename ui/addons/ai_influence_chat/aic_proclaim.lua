-- aic_proclaim.lua - NEWSPOP S1 (Ken 2026-11-08 "lets fix these issues then"; ledger UI-CANVAS-NEWSPOP / DEC-162, answered; canvas
-- "AiLive UI - Every Screen", HUD > WORLD NEWS): every public move a realm makes arrives as its ruler's PROCLAMATION in their own
-- words - Bannerlord's "what's happening in the world", not "X went to war with Y". Code decides WHAT happened (the council's move,
-- its recorded outcome, the public story so far); the ruler writes HOW they tell the galaxy, through the voice service (aic_voice.lua,
-- family "proclamation", counted under "voices"). Written only once the move has LANDED (md Strat_apply -> strat_applied ->
-- aic_influence.lua landed): an offer posted, a war declared, a denunciation made - never a decision that went nowhere, never the
-- council's private assessment. Holds, covert acts and refused moves never proclaim.
-- Shown: the HUD notice stack (in flight; the ship still flies - aic_hudstrip.lua), NEWS > PROCLAMATIONS (the full words, the
-- recorded outcome, the story so far) and the hotkey "Read the latest proclamation" (aic_keys.lua, Ctrl+Shift+N). Its own card (40).
-- SETTINGS > SOCIAL > THE PRESS: "World news pops up" EVERY PUBLIC MOVE* / WARS, PEACE AND ALLIANCES / ONLY WHAT TOUCHES YOU / OFF
-- (NEWS only); "A proclamation is written" IN THE RULER'S OWN WORDS* / THE COUNCIL'S STATEMENT ONLY (no call). Gate: proclaimgate.
-- Ken 2026-11-08 "stop caring about token limits": a proclamation has room (1800 tokens, 1600 characters). ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PROCLAIM] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function now() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end

A.PROC = A.PROC or {}
if A.PROC.pops == nil then A.PROC.pops = 3 end    -- "World news pops up" 3 EVERY PUBLIC MOVE* / 2 WARS, PEACE AND ALLIANCES / 1 ONLY WHAT TOUCHES YOU / 0 OFF
if A.PROC.words == nil then A.PROC.words = 1 end  -- "A proclamation is written" 1 IN THE RULER'S OWN WORDS* / 0 THE COUNCIL'S STATEMENT ONLY
if A.PROC.opens == nil then A.PROC.opens = 1 end  -- 479 "The full card opens" 1 WHEN IT IS SAFE* / 0 ONLY WHEN YOU ASK (aic_proclaim_card.lua)
A.PROC_K = { keep = 40, life = 600, maxTokens = 1800, maxLen = 1600, wait = 180, threadBeats = 5, cardAge = 21600 }   -- 477: 10 min among the notices; 479: a card older than 6 game hours never opens by itself

-- the public moves: the chip the card wears, and whether it is one of the great moves ("WARS, PEACE AND ALLIANCES")
local MOVES = {
    declare_war = { "WAR", true }, ultimatum = { "WAR", true }, refuse_peace = { "WAR", true },
    seek_peace = { "PEACE", true }, accept_peace = { "PEACE", true }, surrender = { "PEACE", true }, demand_reparations = { "PEACE", false },
    offer_alliance = { "POLITICAL", true }, accept_alliance = { "POLITICAL", true }, break_alliance = { "POLITICAL", true },
    denounce = { "POLITICAL", false },
    warn_sanction = { "TRADE", false }, impose_sanction = { "TRADE", false }, lift_sanction = { "TRADE", false },
}
A.PROC_MOVES = MOVES
-- an offer is not a deal: the words may not say it was accepted (design rule: accepted, promised and delivered are distinct)
local OFFER = { "has accepted", "have accepted", "accepted our", "agreed to our", "peace is made", "peace has been made", "peace is signed",
                "signed the", "the war is over", "alliance is sealed", "alliance has been sealed" }
local FORBID = { seek_peace = OFFER, offer_alliance = OFFER, ultimatum = OFFER, demand_reparations = OFFER }

-- ---------------------------------------------------------------- pure (proclaimgate)
-- may this landed sitting be proclaimed? (a hold, a covert act, a refused or lost move, a decision not landed yet - never)
function A.ProclaimIs(e)
    if type(e) ~= "table" or e.held or e.covert or e.refused then return false end
    local k = s(e.kind)
    if k == "" or k == "hold" or k == "spread_rumour" or k == "reinforce_front" or k:find("_protection$") then return false end
    if s(e.target) == "" or s(e.target) == "none" or s(e.target) == "player" then return false end
    local out = s(e.out)
    if out == "" or out:find("^could not be carried out") or out:find("^never took effect") or out == "sent to you" then return false end
    return true
end
-- does it pop on the HUD at this setting? touches = your standing with either side makes it your business
function A.ProclaimPops(kind, pops, touches)
    pops = tonumber(pops) or 3
    if pops <= 0 then return false end
    if pops >= 3 then return true end
    if pops == 2 then return (MOVES[s(kind)] or {})[2] == true end
    return touches == true
end
-- the facts the ruler may use, the plain words (STATEMENT ONLY, and the fallback), the head line.
-- e = the landed sitting (its out is already in names); realm/target = names; thread = the public story so far
-- 499 (live #1109b498: 'Governor of the Segaris Pioneers - Segaris Pioneers'): a post that already names the realm reads once
function A.ProclaimPostLine(post, realm)
    post = (tostring(post or ""):gsub("[%.%s]+$", ""))
    realm = tostring(realm or "")
    if post == "" then return realm end
    if realm ~= "" and post:lower():find(realm:lower(), 1, true) then return post end
    -- 500 (live #1109b499: '... of the Holy Order, ... - Holy Order of the Pontifex'): the realm's head before ' of ' names it too
    local head = realm:match("^(.-)%s+[Oo][Ff]%s+")
    if head and #head >= 6 and post:lower():find(head:lower(), 1, true) then return post end
    return post .. " - " .. realm
end
function A.ProclaimFacts(e, realm, target, thread)
    local facts = {}
    facts[#facts + 1] = realm .. " has just acted before the whole galaxy. On the public record: " .. s(e.out) .. "."
    local said = s(e.said)
    if said ~= "" then facts[#facts + 1] = "The council's own public statement at that sitting: \"" .. said .. "\"" end
    if type(thread) == "table" and #thread > 0 then
        facts[#facts + 1] = "The story so far between " .. realm .. " and " .. target .. " (the public record, oldest beat first):"
        for _, l in ipairs(thread) do facts[#facts + 1] = (s(l):gsub("^%s+", "")) end
    end
    -- 489 (live #1109b487 C-620): the plain version reads like a headline - the council's short first sentence, else the outcome's first
    -- clause - and its body is the statement alone (the card and NEWS show the outcome on their own line)
    local plain = (said ~= "") and ("\"" .. said .. "\"") or (realm .. ": " .. s(e.out) .. ".")
    local first = said:match("^(.-[%.!?])%s") or said
    first = (first:gsub("[%.!?%s]+$", ""))
    local clause = (s(e.out):match("^(.-)%s+%-%s") or s(e.out))
    local title = (first ~= "" and #first <= 60) and first or (clause:sub(1, 1):upper() .. clause:sub(2))
    if title == "" then title = realm end
    return facts, plain, realm .. " - " .. s(e.out), title
end
-- the HUD rows: the newest proclamations still fresh (life seconds), those the setting lets pop, at most n
function A.ProclaimNotices(list, tn, life, pops, n, keyText)
    local out = {}
    tn, life, n = tonumber(tn) or 0, tonumber(life) or 240, tonumber(n) or 1
    for i = #(type(list) == "table" and list or {}), 1, -1 do
        local p = list[i]
        if #out >= n then break end
        if type(p) == "table" and not p.pending and A.ProclaimHeard(p) and tn - (tonumber(p.ht) or tonumber(p.t) or -1e18) <= life
           and A.ProclaimPops(p.kind, pops, p.touches) then   -- 480: pops once, with its words; S3: when its word reaches you
            out[#out + 1] = { verb = "PROCLAMATION", col = "warn", t = tonumber(p.ht) or tonumber(p.t) or tn, proclaim = true,
                title = s(p.realm) .. ((s(p.leader) ~= "") and (" - " .. s(p.leader)) or ""),
                text = s(p.subject) .. ((s(keyText) ~= "") and (" - " .. s(keyText) .. " to read it") or " - read it on NEWS") }
        end
    end
    return out
end
-- the notice stack with the proclamation rows on top of the routine notices (below a ringing call), capped at max
function A.ProclaimOnTop(rows, stack, max)
    local out, calls = {}, {}
    for _, nn in ipairs(stack or {}) do if type(nn) == "table" and nn.call then calls[#calls + 1] = nn end end
    for _, c in ipairs(calls) do out[#out + 1] = c end
    for _, r in ipairs(rows or {}) do out[#out + 1] = r end
    for _, nn in ipairs(stack or {}) do if not (type(nn) == "table" and nn.call) then out[#out + 1] = nn end end
    max = tonumber(max) or #out
    while #out > max and #out > #calls + #(rows or {}) do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------- the store (its own guarded card)
local TOKEN = "aic_proclaim"
A._proc = A._proc or { list = {} }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list, c.shown = 1, A._proc.list, A._proc.shownId   -- 479: the last proclamation the card opened by itself
    A.StoreCard(TOKEN, c)
end
function A.ProclaimHydrate()
    if A._procHydrated then return end
    if not A.LoadCard then A._procLoaded = true; return end
    A._procHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.list) == "table" then
            local have, merged = {}, {}
            for _, p in ipairs(card.list) do if type(p) == "table" then merged[#merged + 1] = p; have[s(p.id)] = true end end
            -- 480: a move whose words were still being written when the game reloaded stands in the council's words
            for _, p in ipairs(card.list) do if type(p) == "table" and p.pending then p.pending = nil; log("proclamation " .. s(p.id) .. " kept in the council's words (the reload cut its words short)") end end
            for _, p in ipairs(A._proc.list) do if not have[s(p.id)] then merged[#merged + 1] = p end end
            table.sort(merged, function(p, q) return (tonumber(p.t) or 0) < (tonumber(q.t) or 0) end)
            while #merged > A.PROC_K.keep do table.remove(merged, 1) end
            A._proc.list = merged
            A._proc.shownId = A._proc.shownId or card.shown
        end
        A._procLoaded = true
        log("proclamations restored: " .. #A._proc.list)
        pcall(A.ProclaimHearTick, now(), nil)   -- S3: word that reached you while away is stamped with its time, not a place
    end)
end
function A.ProclaimStore(p)
    if type(p) ~= "table" or s(p.id) == "" then return false end
    for _, q in ipairs(A._proc.list) do if s(q.id) == s(p.id) then return false end end   -- once per sitting
    A._proc.list[#A._proc.list + 1] = p
    while #A._proc.list > A.PROC_K.keep do table.remove(A._proc.list, 1) end
    save()
    log("PROCLAIM " .. s(p.id) .. " " .. s(p.realm) .. (p.pending and " (its words are being written)" or p.voiced and " (voiced)" or " (statement)") .. ": " .. s(p.subject) .. " | " .. s(p.words):sub(1, 200))
    return true
end
-- 479: the card opened by itself for this proclamation - never again
function A.ProclaimMarkShown(id) A._proc.shownId = id; save() end
-- ---------------------------------------------------------------- S3 NEWS TRAVEL (DEC-162 'the card names when and where the news
-- reached the player; with range OFF it is immediate'). With Comms range ON or SATELLITE a proclamation reaches you when the news would
-- (aic_newstravel.lua NewsDelay, paced by 'News travels'; a commander hears official word at an officer's pace); until then no screen
-- shows it. Comms range OFF or 'News travels' INSTANT: at once.
local okF, ffi = pcall(require, "ffi")
local FC = okF and ffi and ffi.C or nil
if okF and ffi then
    pcall(function() ffi.cdef[[ UniverseID GetPlayerID(void); ]] end)
    pcall(function() ffi.cdef[[ UniverseID GetContextByClass(UniverseID componentid, const char* classname, bool includeself); ]] end)
    pcall(function() ffi.cdef[[ const char* GetComponentName(UniverseID componentid); ]] end)
end
local function playerSector()   -- the hub bar's read (aic_hubframe.lua HubBarRead), proven live
    if not FC then return nil end
    local ok, v = pcall(function()
        local sec = FC.GetContextByClass(FC.GetPlayerID(), "sector", false)
        if not sec or sec == 0 then return nil end
        return ffi.string(FC.GetComponentName(sec))
    end)
    return ok and v or nil
end
-- seconds after a proclamation that its word reaches you (0 = at once)
function A.ProclaimReach(p, range, sector)
    if type(p) ~= "table" or (tonumber(range) or 0) == 0 or not A.NewsDelay then return 0 end
    local ok, h = pcall(A.NewsDelay, { d = (tonumber(p.t) or 0) / 3600, a = s(p.fac), b = s(p.target), loc = "", k = "proclamation" },
        { psector = s(sector), tier = "high", faction = "player", faction_id = "player" })
    return (ok and tonumber(h) and tonumber(h) > 0) and math.floor(tonumber(h) * 3600 + 0.5) or 0
end
function A.ProclaimHeard(p) return type(p) == "table" and (not p.far or p.ht ~= nil) end
function A.ProclaimHeardList()
    local out = {}
    for _, p in ipairs(type(A._proc) == "table" and A._proc.list or {}) do if A.ProclaimHeard(p) then out[#out + 1] = p end end
    return out
end
-- stamp each travelling proclamation when its word reaches you: the time, and the place when you were there to hear it (a stamp
-- taken late, as after a load, keeps the time only). -> true when one changed
function A.ProclaimHearTick(tn, sector)
    tn = tonumber(tn) or now()
    local changed = false
    for _, p in ipairs(A._proc.list) do
        if type(p) == "table" and p.far and p.ht == nil then
            local at = (tonumber(p.t) or tn) + (tonumber(p.reach) or 0)
            if tn >= at then
                p.ht = at
                if tn - at <= 30 and s(sector) ~= "" then p.heardIn = s(sector) end
                changed = true
                log("proclamation " .. s(p.id) .. " reached you" .. ((s(p.heardIn) ~= "") and (" in " .. s(p.heardIn)) or "") .. ", "
                    .. math.floor((at - (tonumber(p.t) or at)) / 60 + 0.5) .. " min after it was proclaimed")
            end
        end
    end
    return changed
end
function A.ProclaimHearNow()
    if not A._procLoaded then return end
    for _, p in ipairs(A._proc.list) do
        if type(p) == "table" and p.far and p.ht == nil and now() >= (tonumber(p.t) or 0) + (tonumber(p.reach) or 0) then
            if A.ProclaimHearTick(now(), playerSector()) then save() end
            return
        end
    end
end
-- 485 RUN NOW: word still on its way arrives now, through the same stamp as a natural arrival (the time now, the sector you are in) -
-- the schedule moves, never the outcome. Behind Test commands. -> how many arrived, what happened
function A.ProclaimArriveNow()
    if A.DEV_COMMANDS == false then return 0, "test commands are off (SETTINGS > OTHER)" end
    local n, tn = 0, now()
    for _, p in ipairs(A._proc.list) do
        if type(p) == "table" and p.far and p.ht == nil then p.reach = math.max(0, tn - (tonumber(p.t) or tn)); n = n + 1 end
    end
    if n > 0 and A.ProclaimHearTick(tn, playerSector()) then save() end
    log("DEBUG RUN NOW proclamations: " .. n .. " arrived now")
    return n, (n == 0) and "none on their way" or (n .. " arrived")
end
-- the line under a proclamation that travelled to you
function A.ProclaimHeardLine(p)
    if type(p) ~= "table" or s(p.heardIn) == "" or not tonumber(p.ht) or not tonumber(p.t) then return "" end
    local m = math.floor((tonumber(p.ht) - tonumber(p.t)) / 60 + 0.5)
    local span = (m < 90) and (m .. " minute" .. ((m == 1) and "" or "s")) or (math.floor(m / 60 + 0.5) .. " hours")
    return "Word reached you in " .. s(p.heardIn) .. ", " .. span .. " after it was proclaimed."
end
-- newest first (NEWS > PROCLAMATIONS)
function A.ProclaimList()
    local out = {}
    for i = #A._proc.list, 1, -1 do if A.ProclaimHeard(A._proc.list[i]) then out[#out + 1] = A._proc.list[i] end end   -- S3: only what has reached you
    return out
end

-- ---------------------------------------------------------------- live
local function fname(id)
    local pic = A._strat and A._strat[id]
    if type(pic) == "table" and s(pic.name) ~= "" then return s(pic.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or tostring(id or "?")
end
local function txt(v)
    if type(v) == "table" then local t = {}; for _, x in ipairs(v) do t[#t + 1] = s(x) end; return table.concat(t, " ") end
    return s(v)
end
-- your standing with either side makes it your business (the DOSSIER's own source)
local function touchesYou(a, b)
    local ok, facs = pcall(function() return A.HubFactions and A.HubFactions() or {} end)
    for _, f in ipairs(ok and type(facs) == "table" and facs or {}) do
        if type(f) == "table" and (s(f.id) == s(a) or s(f.id) == s(b)) then
            local w = s(f.word)
            if w == "ALLIED" or w == "HOSTILE" or w == "ENEMY" then return true end
        end
    end
    return false
end
-- a council move has landed on its sitting (aic_influence.lua landed): proclaim it once
function A.ProclaimLanded(e)
    if not A.ProclaimIs(e) or e.proclaimed then return nil end
    for _, q in ipairs(A._proc.list) do if s(q.id) == s(e.ref) then e.proclaimed = true; return nil end end   -- 480: already kept (its card saved first)
    e.proclaimed = true   -- the councils' book card keeps the mark: a reload never proclaims it again
    local fac, tgt = s(e.fac), s(e.target)
    local realm, target = fname(fac), fname(tgt)
    local L = (A._world and A._world.st and A.WorldLeaderOf) and A.WorldLeaderOf(A._world.st, fac) or nil
    local thread = {}
    if A.StoryThreadFor then local ok, r = pcall(A.StoryThreadFor, fac, 1, A.PROC_K.threadBeats, tgt); if ok and type(r) == "table" then thread = r end end
    local facts, plain, head, ptitle = A.ProclaimFacts(e, realm, target, thread)
    local entry = { id = s(e.ref), fac = fac, realm = realm, target = tgt, targetName = target, kind = s(e.kind),
                    chip = (MOVES[s(e.kind)] or { "POLITICAL" })[1], out = s(e.out), said = s(e.said), head = head,
                    leader = L and s(L.name) or "", post = L and s(L.post) or "", t = now(), thread = thread, touches = touchesYou(fac, tgt) }
    local reach = A.ProclaimReach(entry, A.RANGE_MODE)   -- S3: with Comms range ON its word takes time to reach you
    if reach > 0 then entry.far, entry.reach = true, reach end
    local function store(title, body, voiced)
        entry.subject, entry.words, entry.voiced = s(title), s(body), voiced and true or false
        if entry.pending then   -- 480: the kept council's words become the ruler's in place - one entry, one notice
            entry.pending = nil
            save()
            log("PROCLAIM " .. entry.id .. " " .. entry.realm .. (entry.voiced and " (voiced)" or " (statement)") .. ": " .. entry.subject .. " | " .. entry.words:sub(1, 200))
            return
        end
        A.ProclaimStore(entry)
    end
    if tonumber(A.PROC.words) == 0 or not A.Voice then
        store(ptitle, plain, false)
        return entry
    end
    -- 480 (Codex review 475a9590): kept the moment it lands, so a reload before the words arrive never loses the move
    entry.subject, entry.words, entry.voiced, entry.pending = ptitle, plain, false, true
    A.ProclaimStore(entry)
    local sp = L and { name = s(L.name), role = (s(L.post) ~= "") and s(L.post) or "head of the realm", faction = realm }
        or { name = "The council of " .. realm, role = "the ruling council", faction = realm }
    local manner = L and ((txt(L.speak) .. " " .. txt(L.personality)):gsub("^%s+", ""):gsub("%s+$", "")) or ""
    A.Voice({ family = "proclamation", speaker = sp,
        audience = "You are making a PUBLIC PROCLAMATION to the whole galaxy - it is read out on every station, by friend and enemy alike."
            .. " Speak to the galaxy, not to one person.",
        manner = (manner ~= "") and manner or nil,
        length = "4 to 7 sentences - a proclamation with weight: what was done, why, and what comes next",
        maxLen = A.PROC_K.maxLen, max_tokens = A.PROC_K.maxTokens, wait = A.PROC_K.wait,
        facts = facts,
        brief = "Your realm has just acted before the whole galaxy (" .. s(e.out) .. "). You are proclaiming it: why you did it, what you"
            .. " demand or promise, and what it means for your people and for " .. target .. ".",
        plain = { title = ptitle, body = plain, sender = realm },
        forbid = FORBID[s(e.kind)], key = "proc_" .. s(e.ref), deliver = store })
    return entry
end

if RegisterEvent then pcall(RegisterEvent, "AIChat.poll", function() pcall(A.ProclaimHearNow) end) end   -- S3: word arriving
if A.GuardStore then A.GuardStore(TOKEN, save, A.ProclaimHydrate) else A.ProclaimHydrate() end
log("aic_proclaim.lua loaded (" .. ((tonumber(A.PROC.words) == 0) and "statement only" or "the ruler's own words") .. ")")
