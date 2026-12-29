-- aic_rumours.lua - CLAUDE W1 WHISPER CAMPAIGN (Ken 2026-11-06; Subterfuge proposition section 15, Notion
-- 4104618ed15b81a19be5fb8b87fe4784; ledger WHISPER-CAMPAIGN DEC-124). Ken's Bannerlord example: a noble spread a rumour to the
-- population, the leadership picked it up, the world narration said it was received very negatively.
--
-- W1a (this file): the commander orders one of his officers to spread a story about a realm.
--   1. ORDER: an own officer hears it (aic_gossip already knows covert work when it is on the table) and DECIDES - the existing
--      check, or he says he will. Refused or failed: nothing spreads, and the order lapses.
--   2. RECORD: R-n keeps its whole chain - origin (the commander, never shown to anyone in the world), the spreader (that
--      officer), each realm that heard it and from whom. Severity comes from the harm the story alleges: an insult or a trespass
--      1, a raid, a theft or treachery 2, a killing 3, a massacre 4. Nothing here invents an engine fact: a rumour is talk.
--   3. TRAVEL: the realm(s) it was spread among hear it after a hop; the accused hears that it is being said one hop later.
--   4. NARRATION: the first time a realm hears it, one world-ledger row (src = model, public) - the newscast and every NPC's
--      "talk going around" carry it as unconfirmed talk, and each hearer rolls belief as they already do (aic_truthclass).
--   5. COUNCIL: the hearing realm's council is pressed by the galaxy-tale path (TruthEventPress, cap 40: talk alone never
--      convenes a council) and reads it as a report; how hard depends on the severity and whether the accused's record fits.
--   6. TRACE: the accused's council reads the talk about itself at its sitting; with "Rumours can be traced" ON it rolls ONCE -
--      its people asking around against the spreader's discretion (his duty and suspicion). Traced: the spreader is named, the
--      realm's representative tells the commander in person, trusts him less, and its council believes his word less from then
--      on (the claims engine's "caught" count - section 14 P3).
-- W1b (live 335): a realm that BELIEVES the story cools toward the accused - 0.01 x severity, down to the floor the player chose;
--   the engine applies it (md ai_influence_diplomacy, the marked CLAUDE W1b block, Codex's delegation) and answers.
-- W1c (336): REALMS start rumours. A council at war or with an old rival may choose spread_rumour (a legal move like any other,
--   offered only with its grounds, at most once a day): it names who hears it and writes the story. The chain keeps that realm as
--   the origin; the accused may trace it back to that realm's agents. A realm at war with the commander, or one that caught his
--   officers spreading lies about it, may spread a story about HIM: it reaches him as talk, and his people may trace who started it.
--   The choice is covert: the councils' public book shows a closed-door sitting, never the move.
-- Public opinion (W2) is below.
-- SETTINGS > POLITICAL > ESPIONAGE "Whisper campaigns" ON* / OFF, "Rumours can be traced" ON* / OFF and
-- "How far a rumour moves relations" UP TO HOSTILE* / UP TO WAR / NEVER, "Realms start rumours" ON* / OFF.
-- No new model call: the order rides the conversation already being had; travel, belief and the trace are code.
-- DEBUG > RUMOURS lists every rumour with its chain. Gate: tools/rumourgate_test.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][RUMOURS] " .. tostring(m)) end end

A.RUMOURS = A.RUMOURS or {}
if A.RUMOURS.on == nil then A.RUMOURS.on = true end         -- "Whisper campaigns" ON* / OFF
if A.RUMOURS.trace == nil then A.RUMOURS.trace = true end   -- "Rumours can be traced" ON* / OFF
if A.RUMOURS.rel == nil then A.RUMOURS.rel = 1 end          -- "How far a rumour moves relations" 1 UP TO HOSTILE* / 2 UP TO WAR / 0 NEVER
if A.RUMOURS.realms == nil then A.RUMOURS.realms = true end -- "Realms start rumours" ON* / OFF (W1c)
-- hopS: one hop of talk (the roster pass that delivers it runs every 600 s, so the audience hears within two passes and the
-- accused within three); holdS: talk older than two days is old news
A.RUMOURS_K = { keep = 30, pendingS = 900, hopS = 900, holdS = 172800, saidMax = 160, press = { 10, 20, 30, 40 },
    realmCoolS = 86400, realmTargets = 2, realmDisc = 50, realmTracePress = 30 }   -- W1c: a realm starts at most one a day

local function now() return (GetCurTime and tonumber(GetCurTime())) or 0 end
local function s(x) return tostring(x == nil and "" or x) end
local function fname(id)
    if id == "player" then return "the commander" end   -- W1c: a story can be about him
    if A.ClaimRealmName then return A.ClaimRealmName(id) end
    local p = A._strat and A._strat[id]
    if type(p) == "table" and p.name and p.name ~= "" then return tostring(p.name) end
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
    return (ok and n and n ~= "") and tostring(n) or "another realm"
end
local function clean(x, n)
    local t = (s(x):gsub("[%c\"]", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
    n = n or 120
    if #t > n then t = (t:sub(1, n - 3):gsub("%s+%S*$", "")) .. "..." end
    return t
end
-- pure (live 323): the story is the first sentence after "that" - "...butchered their crews. Keep it quiet." was recorded whole, and
-- "Keep it quiet" (said to the officer) would have gone out on the news. Also cleans a story recorded before this (R-1).
function A.RumourStory(said)
    local t = s(said):gsub("^%s+", "")
    local first = t:match("^(.-[%.!])%s") or t
    return (first:gsub("[%.!]+$", ""))
end

-- ---------------------------------------------------------------- the store (its own guarded card, merged never replaced)
local TOKEN = "aic_rumours"
A._rumours = A._rumours or { list = {}, seq = 0 }
local function key(r) return s(r.about) .. "|" .. s(r.t) .. "|" .. s(r.said) end
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.rumours, c.seq, c.realmLast = 1, A._rumours.list, A._rumours.seq, A._rumours.realmLast
    A.StoreCard(TOKEN, c)
end
A.RumoursSave = save
local function trim(list)
    while #list > A.RUMOURS_K.keep do
        local r = table.remove(list, 1)
        log("ARCHIVE " .. s(r.id) .. " (about " .. s(r.about) .. ") - the oldest of " .. (A.RUMOURS_K.keep + 1))
    end
end
function A.RumoursHydrate()
    if A._rumoursHydrated or not A.LoadCard then return end
    A._rumoursHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.rumours) == "table" then
            local merged, seen = {}, {}
            for _, r in ipairs(card.rumours) do if type(r) == "table" and r.about then merged[#merged + 1] = r; seen[key(r)] = true end end
            local seq = math.max(tonumber(card.seq) or 0, #merged)
            for _, r in ipairs(A._rumours.list or {}) do
                if not seen[key(r)] then seq = seq + 1; r.id = "R-" .. seq; merged[#merged + 1] = r end
            end
            trim(merged)
            A._rumours.list, A._rumours.seq = merged, seq
            A._rumours.realmLast = A._rumours.realmLast or {}
            for f, at in pairs(type(card.realmLast) == "table" and card.realmLast or {}) do
                if A._rumours.realmLast[f] == nil then A._rumours.realmLast[f] = at end
            end
        end
        log("rumours restored: " .. #(A._rumours.list or {}) .. " rumour(s) with their chains")
    end)
end

-- ---------------------------------------------------------------- pure: what the story alleges, how grave
local GRAVE = {
    { 4, { "massacre", "slaughter", "genocide", "atrocit", "butcher", "rape", "raping", "raped", "wiped out", "exterminat" } },
    { 3, { "murder", "killed", "kill ", "killing", "assassin", "execut", "fired on", "shot down", "destroyed" } },
    { 2, { "raid", "pillag", "plunder", "stole", "steal", "theft", "smuggl", "pirat", "sabotag", "betray", "traitor", "spying",
           "spies", "brib", "corrupt", "piracy", "blockad", "seiz" } },
}
function A.RumourSeverity(text)
    local low = " " .. s(text):lower() .. " "
    for _, g in ipairs(GRAVE) do
        for _, w in ipairs(g[2]) do if low:find(w, 1, true) then return g[1] end end
    end
    return 1
end

-- pure: does this line ask an officer to spread a story about a realm? -> { about, aud = { ids }, said } or nil
-- realms = { [id] = name }; the realm named after "among / to / in / across / around" is the audience; the realm the story is
-- about is the other (or the only) one. A question asks; it orders nothing.
local SPREAD = { "spread", "whisper", "put it about", "put about", "let it be known", "make sure people hear", "word around",
    "word out", "tell people", "tell everyone", "rumour", "rumor", "propaganda", "disinformation", "smear" }
local AMONG = { "among", "amongst", "to", "in", "across", "around", "through", "throughout" }
function A.RumourFromOrder(text, realms)
    local raw = s(text)
    local low = " " .. raw:lower():gsub("[^%a' ]", " ") .. " "
    if raw:find("?", 1, true) then return nil end
    local spread = false
    for _, w in ipairs(SPREAD) do if low:find(w, 1, true) then spread = true; break end end
    if not spread or not A.ClaimRealmsNamed then return nil end
    -- "spread among the Argon THAT the Holy Order massacred Teladi civilians": realms before "that" hear it, the first realm
    -- after it is the accused, any other realm in the story is part of the story (the victim)
    local cut = raw:lower():find("%f[%a]that%f[%A]")
    if cut then
        local before, after = raw:sub(1, cut - 1), raw:sub(cut + 4)
        local inAfter, hA = A.ClaimRealmsNamed(after, realms, nil)
        if #inAfter >= 1 then
            local first = hA[1]
            for _, h in ipairs(hA) do if (tonumber(h.at) or 0) < (tonumber(first.at) or 0) then first = h end end
            local aud = {}
            for _, id in ipairs((A.ClaimRealmsNamed(before, realms, nil))) do if id ~= first.id and #aud < 2 then aud[#aud + 1] = id end end
            return { about = first.id, aud = aud, said = clean(A.RumourStory(after), A.RUMOURS_K.saidMax) }
        end
    end
    local named, hits = A.ClaimRealmsNamed(raw, realms, nil)
    if #named == 0 or #named > 2 then return nil end
    local aud, about = {}, nil
    if #named == 2 then
        -- the audience is the realm a preposition points at; the other is the story's subject
        local function audienceAt(h)
            local before = low:sub(1, math.max(1, (tonumber(h.at) or 1) + 1))
            local last = before:match("(%a+)%s+the%s*$") or before:match("(%a+)%s*$")
            for _, p in ipairs(AMONG) do if last == p then return true end end
            return false
        end
        local a1, a2 = audienceAt(hits[1]), audienceAt(hits[2])
        if a1 and not a2 then aud, about = { hits[1].id }, hits[2].id
        elseif a2 and not a1 then aud, about = { hits[2].id }, hits[1].id
        else aud, about = { hits[1].id }, hits[2].id end   -- "tell the Argon the Paranid ..." - the first named hears it
    else
        about = named[1]
    end
    local said = raw:match("[Tt]hat%s+(.+)$") or raw
    return { about = about, aud = aud, said = clean(A.RumourStory(said), A.RUMOURS_K.saidMax) }
end

-- pure: with no audience named, the story is spread where it is wanted - among the realms at war with the accused (belief
-- follows desire); none at war: nobody is named and the officer has nowhere to spread it
function A.RumourAudienceFor(about, pics)
    local out = {}
    for id, p in pairs(type(pics) == "table" and pics or {}) do
        if id ~= about and type(p) == "table" and type(p.wars) == "table" then
            for _, w in ipairs(p.wars) do
                local e = (type(w) == "table") and (w.enemy or w.id or w[1]) or w
                if e == about then out[#out + 1] = id; break end
            end
        end
    end
    table.sort(out)
    while #out > 2 do table.remove(out) end
    return out
end

-- pure: does the accused's record fit the story? at war or fighting lately = it fits (a raid story about a raider spreads)
function A.RumourFits(about, pics)
    local p = type(pics) == "table" and pics[about] or nil
    return type(p) == "table" and type(p.wars) == "table" and #p.wars > 0
end

-- pure: the spreader's discretion 5..95 (careful + suspicious = hard to trace) from his minted traits (0..10)
function A.RumourDiscretion(traits)
    traits = type(traits) == "table" and traits or {}
    local duty, susp = tonumber(traits.duty) or 5, tonumber(traits.suspicion) or 5
    return math.max(5, math.min(95, math.floor(5 * (duty + susp) + 0.5)))
end
-- pure: the accused's chance to trace it: 60 against a careless talker, down to 15 against the most careful
function A.RumourTraceChance(disc)
    return math.max(10, math.min(80, 65 - math.floor((tonumber(disc) or 50) / 2)))
end

-- ---------------------------------------------------------------- what the officer is told (live 322)
-- Callum Peterson and Cerise Rider both refused 'spread the word among the Argon that ...' as "beyond my orders": nothing told
-- them it is something they CAN do (their manual lists only ship orders). On a line that orders a story spread - own crew only -
-- the reply's instructions say it is within their power and that whether they do it is theirs. Rides ClaimSchemaFor's hook.
A.RUMOUR_SCHEMA = " A STORY TO SPREAD: the commander is ordering you to spread word about a realm among another realm's people."
    .. ' That is within your power - talk in bars and on the docks, a word to traders and crews passing through - and whether you'
    .. ' do it is your choice: your conscience, your duty and what you make of the story decide. If you take it on, say so plainly,'
    .. ' never tell anyone it was ordered, and include "opsec":true. If you will not, say so and why.'
-- live 324: with "Whisper campaigns" OFF, Brina Gerra still answered "Understood, Commander. I'll circulate the word among the
-- Teladi contacts..." - a promise nothing would keep. OFF tells the officer plainly that it is not something he can do.
A.RUMOUR_SCHEMA_OFF = " A STORY TO SPREAD: the commander is asking you to spread word about a realm among another realm's people."
    .. " That is not something you can do at present - tell him so plainly and do not promise it or say you have started."
function A.RumourOrderSchema(T)
    if type(T) ~= "table" or type(T.ctx) ~= "table" then return "" end
    if not (A.WorldOwnCrew and A.WorldOwnCrew(T)) then return "" end
    local said = (A.KnowSaid and (A.KnowSaid(T.text))) or T.text
    if not A.RumourFromOrder(said, A.ClaimRealms and A.ClaimRealms() or {}) then return "" end
    if not A.RUMOURS.on then
        log("STORY order with whisper campaigns OFF: the officer is told it cannot be done (no promise)")
        return A.RUMOUR_SCHEMA_OFF
    end
    log("STORY order: the officer is told it is within his power - he decides")
    return A.RUMOUR_SCHEMA
end

-- ---------------------------------------------------------------- the record line (live 325)
-- With "Whisper campaigns" OFF and the officer TOLD it could not be done, Brina Gerra still answered "I'll let the rumor ...
-- circulate quietly among the Teladi" - the floor model kept its own history's habit. Dialogue must agree with the outcome, so the
-- game writes what really happened under the reply, as it does for orders ("[Confirmed: ...]", "[Not carried out: ...]").
-- live 327: written at once, the record landed ABOVE his reply (the hook runs before the reply reaches the transcript). It waits
-- in a queue and aic_menu.lua writes it right under his words when the reply arrives (as it does the doctrine record).
A._rumourChanQueue = A._rumourChanQueue or {}
function A.RumourChanRecord(name, text)
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if tmg and tmg.currentContext and tostring(tmg.currentContext.target) == tostring(name or "") then
        A._rumourChanQueue[#A._rumourChanQueue + 1] = { target = tostring(name or ""), text = text }
        return true
    end
    return false
end
-- called by aic_menu.lua right after it writes the reply: the queued records go under it, only into their own conversation
function A.RumourChanFlush(menu)
    local q = A._rumourChanQueue or {}
    A._rumourChanQueue = {}
    local n = 0
    for _, e in ipairs(q) do
        if type(menu) == "table" and menu.currentContext and tostring(menu.currentContext.target) == e.target then
            menu.history = menu.history or {}
            table.insert(menu.history, { role = "assistant", err = true, text = e.text })
            n = n + 1
        end
    end
    return n
end
-- shared (offered to Codex on the S4a row, live 334): any system's game record for the conversation open with that name, written
-- UNDER that character's next reply (aic_menu.lua flushes the queue right after the reply enters the transcript).
A.ChanRecordAfterReply = A.RumourChanRecord
local function audWords(aud)
    local w = {}
    for _, f in ipairs(aud or {}) do w[#w + 1] = "the " .. fname(f) end
    return (#w > 0) and table.concat(w, " and ") or "the realms at war with them"
end

-- ---------------------------------------------------------------- order -> agreed -> rumour
A._rumourPending = A._rumourPending or {}
-- called after an own-crew reply (aic_gossip GossipNote): the commander has put a story on the table
function A.RumourNote(token, name, playerText)
    if s(token) == "" then return nil end
    local realms = A.ClaimRealms and A.ClaimRealms() or {}
    local o = A.RumourFromOrder((A.KnowSaid and (A.KnowSaid(playerText))) or playerText, realms)
    if not o then return nil end
    if not A.RUMOURS.on then
        A.RumourChanRecord(name, "[Not carried out: whisper campaigns are switched off - no story spreads.]")
        log("ORDER to spread a story with whisper campaigns OFF - recorded as not carried out")
        return nil
    end
    o.t, o.name, o.turn = now(), s(name), true
    A._rumourPending[s(token)] = o
    log("ORDER heard by " .. o.name .. ": spread that " .. o.said .. " (about " .. fname(o.about) .. "; waits for his answer)")
    return o
end
-- called when the officer takes covert work on (aic_gossip GossipAgreed): the pending order becomes a rumour
function A.RumourAgreed(token, card, why)
    local o = A._rumourPending[s(token)]
    if not o or not A.RUMOURS.on then return nil end
    A._rumourPending[s(token)] = nil
    local t = now()
    if t - (tonumber(o.t) or 0) > A.RUMOURS_K.pendingS then log("ORDER lapsed for " .. o.name .. " (answered too late)"); return nil end
    local pics = A.ClaimPics and A.ClaimPics() or {}
    local aud = (#(o.aud or {}) > 0) and o.aud or A.RumourAudienceFor(o.about, pics)
    if #aud == 0 then log("ORDER " .. o.name .. " took it on, but no realm is named to spread it among and none is at war with " .. fname(o.about) .. " - nothing spreads"); return nil end
    local traits = (type(card) == "table" and A.DndTraits and A.DndTraits(card, token, "player")) or (type(card) == "table" and card.dnd) or {}
    A._rumours.seq = (tonumber(A._rumours.seq) or 0) + 1
    local r = { id = "R-" .. A._rumours.seq, t = t, about = o.about, said = o.said, sev = A.RumourSeverity(o.said),
        by = { tok = s(token), name = o.name, disc = A.RumourDiscretion(traits) }, origin = "commander",
        chain = { { who = "the commander", t = o.t }, { who = o.name, tok = s(token), t = t, how = "ordered" } }, heard = {} }
    for _, f in ipairs(aud) do r.heard[f] = { due = t + A.RUMOURS_K.hopS, from = "spreader" } end
    r.heard[o.about] = r.heard[o.about] or { due = t + 2 * A.RUMOURS_K.hopS, from = aud[1], accused = true }
    A._rumours.list[#A._rumours.list + 1] = r
    trim(A._rumours.list)
    save()
    A.RumourChanRecord(o.name, "[Under way: " .. o.name .. " is spreading the story among " .. audWords(aud) .. ".]")
    if A.DemandBreach then pcall(A.DemandBreach, o.about, "stories", "his officer " .. o.name .. " spread another story about them") end
    log("RUMOUR " .. r.id .. " started by " .. o.name .. " (" .. s(why) .. "): that " .. r.said .. " (about " .. fname(r.about) .. ")"
        .. " - severity " .. r.sev .. ", spread among " .. table.concat(aud, ","))
    return r
end

function A.RumourAfterReply(token)
    local o = A._rumourPending[s(token)]
    if not o or not o.turn then return nil end
    o.turn = nil
    A.RumourChanRecord(o.name, "[Not carried out: " .. o.name .. " did not take the story on.]")
    log("ORDER " .. o.name .. " did not take the story on (it stays open for this conversation)")
    return true
end

-- ---------------------------------------------------------------- travel: deliver what is due (the roster pass calls it)
local function line(r, f)
    return "word is spreading among the " .. fname(f) .. " that " .. A.RumourStory(r.said)
end
function A.RumoursTick(t)
    t = tonumber(t) or now()
    if A.OpinionTick then pcall(A.OpinionTick, t) end   -- W2: opinion fades and presses on its own setting
    if A.DemandsTick then pcall(A.DemandsTick, t) end   -- POPULARITY S3: a demand's deadline passes
    if not A.RUMOURS.on then return 0 end
    local n, pics = 0, nil
    for _, r in ipairs(A._rumours.list or {}) do
        for f, h in pairs(r.heard or {}) do
            if not h.at and t >= (tonumber(h.due) or 0) and t - (tonumber(r.t) or t) <= A.RUMOURS_K.holdS then
                h.at = t
                r.chain[#r.chain + 1] = { who = f, realm = true, t = t, from = h.from }
                n = n + 1
                if not h.accused then
                    pics = pics or (A.ClaimPics and A.ClaimPics() or {})
                    local fits = A.RumourFits(r.about, pics)
                    local amt = A.RUMOURS_K.press[r.sev] or 10
                    amt = fits and math.floor(amt * 1.5) or math.floor(amt / 2)
                    local pressed = A.TruthEventPress and A.TruthEventPress(amt) or 0
                    h.fits = fits
                    local L = line(r, f)
                    if A.AddWorldEvent then
                        local day = (A.GameDay and A.GameDay()) or 0
                        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, "dyn_social", f, r.about, L, day,
                            { src = "model", vis = "public", af = f, bf = r.about, i = 20 + 10 * r.sev, cred = 30, ap = "political" })
                        if A.PersistWorldEvents then pcall(A.PersistWorldEvents) end
                    end
                    -- CF19 (Codex, 2026-11-06): only pressure the council TOOK is recorded or logged as pressure (StratEngage answers)
                    local taken = false
                    if pressed > 0 and A.StratEngage then local okE, adm = pcall(A.StratEngage, f, pressed, (A.TRUTH_GALAXY_PREFIX or "galaxy event: ") .. L); taken = okE and adm == true end
                    h.press = taken and pressed or 0
                    local okB, believed = false, nil
                    if A.OpinionHear then okB, believed = pcall(A.OpinionHear, f, r.about, r.sev, fits, r.id, t) end   -- W2: and its people decide
                    if not okB then believed = nil end
                    pcall(A.RumourRelation, r, f, h, believed, fits)   -- W1b: a realm that believes it cools toward the accused
                    log("HEARD " .. r.id .. " by the " .. fname(f) .. (fits and " (it fits " .. fname(r.about) .. "'s record)" or " (nothing on record fits it)")
                        .. " - " .. (taken and ("presses their council " .. pressed) or ((pressed > 0) and "their council did not take the pressure" or "under the tale cap - no pressure"))
                        .. "; on the wire as talk")
                elseif f == "player" then
                    pcall(A.RumourReachesCommander, r, h, t)   -- W1c: talk about the commander reaches him
                else
                    log("HEARD " .. r.id .. " by " .. fname(f) .. " itself - talk about them, from the " .. fname(h.from))
                end
            end
        end
    end
    if n > 0 then save() end
    return n
end

-- ---------------------------------------------------------------- W1b: a believed rumour moves relations (Ken DEC-124 R1)
-- Belief is the people's roll (W2). When the people have no say (NOT AT ALL, or a realm whose people never count) the realm rolls
-- the same odds on its own seed. The engine applies the change (md ai_influence_diplomacy Rumour_relation, the CLAUDE W1b block)
-- and answers APPLIED / NOOP / REFUSED: that answer, not the asking, is what DEBUG > RUMOURS shows. The commander is never a
-- party here (that path comes with W1c, when realms start rumours about him).
function A.RumourBelieves(r, f, believed, fits)
    if believed ~= nil then return believed == true end
    local chance = A.OPINION_K.believe + (fits and A.OPINION_K.fit or -A.OPINION_K.fit)
    local roll = A.Roll100 and A.Roll100("rumour|rel|" .. s(r.id) .. "|" .. s(f)) or 100
    return roll <= chance
end
function A.RumourRelation(r, f, h, believed, fits)
    if type(r) ~= "table" or type(h) ~= "table" or h.accused then return nil end
    if f == "player" or r.about == "player" then
        h.rel = { st = "HELD", why = "the commander is not a party a rumour moves yet" }
        return nil
    end
    if not A.RumourBelieves(r, f, believed, fits) then
        h.rel = { st = "DOUBTED", why = "they did not believe it" }
        log("REL " .. s(r.id) .. " " .. s(f) .. " did not believe it - no relation change")
        return false
    end
    local mode = tonumber(A.RUMOURS.rel)
    if mode ~= 0 and mode ~= 1 and mode ~= 2 then mode = 1 end
    h.rel = { st = "ASKED", mode = mode }
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "rumour_relation", { a = f, b = r.about, severity = r.sev, mode = mode, id = r.id })
    end
    log("REL asked " .. s(r.id) .. " " .. s(f) .. "->" .. s(r.about) .. " severity " .. s(r.sev) .. " mode " .. mode)
    return true
end
-- the engine's answer: 'id=|a=|b=|st=|old=|new=|why='
function A.RumourRelationResult(wire)
    local q = {}
    for k, v in tostring(wire or ""):gmatch("(%w+)=([^|]*)") do q[k] = v end
    for _, r in ipairs(A._rumours.list or {}) do
        if s(r.id) == s(q.id) and s(r.about) == s(q.b) then
            local h = r.heard and r.heard[q.a]
            if h then
                h.rel = { st = q.st, old = tonumber(q.old), new = tonumber(q.new), why = ((q.why or "") ~= "" and q.why or nil),
                    mode = h.rel and h.rel.mode }
                save()
                log("RUMOUR " .. s(q.id) .. " " .. s(q.a) .. "->" .. s(q.b) .. " " .. s(q.st) .. " " .. s(q.old) .. " -> " .. s(q.new)
                    .. (((q.why or "") ~= "") and (" (" .. q.why .. ")") or ""))
                return h.rel
            end
        end
    end
    log("RUMOUR relation answer for an unknown rumour or pair: " .. tostring(wire))
    return nil
end
local function relWords(x)
    if type(x) ~= "table" then return "" end
    if x.st == "APPLIED" then return string.format(", relation %.2f -> %.2f", tonumber(x.old) or 0, tonumber(x.new) or 0) end
    return ", relation " .. s(x.st) .. (x.why and (" - " .. s(x.why)) or "")
end

-- ---------------------------------------------------------------- W1c: realms start rumours (a council's covert move)
local NOT_TARGET = { xenon = true, khaak = true, player = true }
local function inList(t, x) for _, y in ipairs(t) do if y == x then return true end end return false end
-- pure: who hears a realm's story - the two realms warmest toward it (its agents are welcome there), never the target, never
-- the Xenon or the Kha'ak, never a realm it is at war with
function A.RumourRealmAudience(fac, target, rels)
    local war = (A.REL and A.REL.WAR) or -0.1
    local c = {}
    for x, v in pairs(type(rels) == "table" and rels or {}) do
        if x ~= fac and x ~= target and not NOT_TARGET[x] and (tonumber(v) or -1) > war then c[#c + 1] = { id = x, v = tonumber(v) or 0 } end
    end
    table.sort(c, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.id < b.id end)
    local out = {}
    for i = 1, math.min(2, #c) do out[i] = c[i].id end
    return out
end
-- the council's legal list (aic_strategy StratLegalActions calls it, CLAUDE W1c hook): spread_rumour against a realm it is at
-- war with or an old rival (at most realmTargets), and against the commander when it is at war with him or caught his officers
-- spreading lies about it. Not within realmCoolS of its last story. Each line names who could hear it.
function A.RumourLegal(out, fac, pic, st, tnow)
    -- POPULARITY S3 (aic_patronage.lua): a ruler's demands of the commander ride this hook, on their own settings
    local nd = 0
    if A.DemandLegal and type(out) == "table" then local okD, k = pcall(A.DemandLegal, out, fac, pic, st, tnow); nd = (okD and tonumber(k)) or 0 end
    if type(out) ~= "table" or type(pic) ~= "table" or not A.RUMOURS.on or not A.RUMOURS.realms then return nd end
    if NOT_TARGET[fac] then return 0 end
    local t = tonumber(tnow) or now()
    local last = A._rumours.realmLast and tonumber(A._rumours.realmLast[fac])
    if last and t - last < A.RUMOURS_K.realmCoolS then return 0 end
    local rels = type(pic.rels) == "table" and pic.rels or {}
    local locked = type(pic.relLocked) == "table" and pic.relLocked or {}
    local war = (A.REL and A.REL.WAR) or -0.1
    local ids, targets = {}, {}
    for g in pairs(rels) do ids[#ids + 1] = g end
    table.sort(ids)
    for _, g in ipairs(ids) do
        if g ~= fac and not NOT_TARGET[g] and not locked[g] and (tonumber(rels[g]) or 0) <= war then targets[#targets + 1] = g end
    end
    local riv = {}
    for key in pairs(A.STRAT_RIVALS or {}) do
        local a, b = tostring(key):match("^(.-)|(.-)$")
        local g = (a == fac and b) or (b == fac and a) or nil
        if g and rels[g] ~= nil and not NOT_TARGET[g] and not locked[g] and not inList(targets, g) then riv[#riv + 1] = g end
    end
    table.sort(riv)
    for _, g in ipairs(riv) do targets[#targets + 1] = g end
    while #targets > A.RUMOURS_K.realmTargets do table.remove(targets) end
    local caught = (A._claims and A._claims.caught and tonumber(A._claims.caught[fac])) or 0
    -- POPULARITY S2: ...or one whose people now think better of him than of their own government (aic_patronage CrownOutshone)
    local outshone = A.CrownOutshone and A.CrownOutshone(fac, t)
    if (tonumber(pic.relp) and tonumber(pic.relp) <= war) or caught > 0 or outshone then targets[#targets + 1] = "player" end
    local n = 0
    for _, g in ipairs(targets) do
        local aud = A.RumourRealmAudience(fac, g, rels)
        if #aud > 0 then
            local names = {}
            for _, x in ipairs(aud) do names[#names + 1] = '"' .. x .. '" (' .. fname(x) .. ')' end
            out[#out + 1] = { kind = "spread_rumour", target = g, aud = aud,
                text = "have your agents put a story about " .. fname(g) .. " about among another realm's people - never announced, and it"
                    .. " may be traced back to you. Who hears it goes in \"among\": " .. table.concat(names, " or ")
                    .. "; the story itself, one sentence, in \"story\"" }
            n = n + 1
        end
    end
    return n
end
function A.RumourIsMove(kind) return kind == "spread_rumour" or (A.DemandIsMove ~= nil and A.DemandIsMove(kind)) end
-- the answer's extra fields, asked for only when the move is on the list (other councils' prompts stay byte-identical)
function A.RumourSchemaFields(legal)
    for _, x in ipairs(type(legal) == "table" and legal or {}) do
        if type(x) == "table" and x.kind == "spread_rumour" then
            return '"story":"<ONLY for spread_rumour: the story your agents put about, one sentence>",'
                .. '"among":"<ONLY for spread_rumour: the id of the realm that hears it, from that line>",'
        end
    end
    return ""
end
-- the council chose it (aic_strategy dispatch, CLAUDE W1c branch): late-validated against the line it was offered; the story is
-- the council's own words, first sentence; an audience not on the line falls back to the line's first; no story, nothing spreads
function A.RumourCouncilApply(fac, d, legal, st)
    if type(d) == "table" and A.DemandIsMove and A.DemandIsMove(d.kind) then return A.DemandApply(fac, d, legal) end   -- S3
    if type(d) ~= "table" or d.kind ~= "spread_rumour" then return nil end
    if not (A.RUMOURS.on and A.RUMOURS.realms) then
        log("COUNCIL " .. s(fac) .. " chose to spread a story, but realms starting rumours is OFF - nothing spreads")
        return nil
    end
    local x
    for _, y in ipairs(legal or {}) do if type(y) == "table" and y.kind == "spread_rumour" and y.target == d.target then x = y end end
    if not x then log("COUNCIL " .. s(fac) .. " spread_rumour against " .. s(d.target) .. " was not on its list - nothing spreads"); return nil end
    local among = s(d.among):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local hit
    for _, a in ipairs(x.aud or {}) do if a == among or fname(a):lower() == among then hit = a end end
    if not hit then
        if among ~= "" then log("COUNCIL " .. s(fac) .. " named " .. among .. " to hear it - not on its line; " .. s((x.aud or {})[1]) .. " hears it") end
        hit = (x.aud or {})[1]
    end
    if not hit then return nil end
    local story = clean(A.RumourStory((s(d.story):gsub("^%s*[Tt]hat%s+", ""))), A.RUMOURS_K.saidMax)
    if story == "" then
        log("COUNCIL " .. s(fac) .. " chose to spread a story about " .. fname(d.target) .. " but wrote none - nothing spreads")
        return nil
    end
    return A.RumourStartByRealm(fac, d.target, hit, story)
end
-- a realm's council starts a story: the chain keeps the realm as its origin (DEBUG shows it; nobody in the world is told)
function A.RumourStartByRealm(fac, target, among, story)
    if s(fac) == "" or s(target) == "" or s(among) == "" or fac == target or among == target or among == fac then return nil end
    local t = now()
    A._rumours.seq = (tonumber(A._rumours.seq) or 0) + 1
    local r = { id = "R-" .. A._rumours.seq, t = t, about = target, said = clean(story, A.RUMOURS_K.saidMax), sev = A.RumourSeverity(story),
        by = { realm = fac, name = "agents of " .. fname(fac), disc = A.RUMOURS_K.realmDisc }, origin = fac,
        chain = { { who = fac, realm = true, t = t, how = "its council started it" } }, heard = {} }
    r.heard[among] = { due = t + A.RUMOURS_K.hopS, from = fac }
    r.heard[target] = { due = t + 2 * A.RUMOURS_K.hopS, from = among, accused = true }
    A._rumours.list[#A._rumours.list + 1] = r
    A._rumours.realmLast = A._rumours.realmLast or {}
    A._rumours.realmLast[fac] = t
    trim(A._rumours.list)
    save()
    log("RUMOUR " .. r.id .. " started by the council of " .. fname(fac) .. ": that " .. r.said .. " (about " .. fname(target) .. ")"
        .. " - severity " .. r.sev .. ", among " .. fname(among))
    return r
end
-- the accused realm traced a story to the realm that started it: its council is pressed and reads who it was (no word to the
-- commander - it is not his story)
function A.RumourTracedRealm(r, fac)
    r.chain[#r.chain + 1] = { who = fac, realm = true, t = now(), how = "traced it to " .. fname(r.origin) }
    local taken = false
    if A.StratEngage then
        local okE, adm = pcall(A.StratEngage, fac, A.RUMOURS_K.realmTracePress, "your people traced lies about you to the agents of " .. fname(r.origin))
        taken = okE and adm == true   -- CF19
    end
    log("TRACED " .. r.id .. ": " .. fname(fac) .. " traced it to the agents of " .. fname(r.origin) .. " - "
        .. (taken and ("presses its council " .. A.RUMOURS_K.realmTracePress) or "its council did not take the pressure"))
    return true
end
local function lower1(x) return (s(x):gsub("^The ", "the "):gsub("^An ", "an "):gsub("^A ", "a ")) end
-- talk about the commander reaches him (a message, not a call); with tracing ON his people try once to find who started it
function A.RumourReachesCommander(r, h, t)
    t = tonumber(t) or now()
    local where = {}
    for x, hx in pairs(r.heard or {}) do if not hx.accused and hx.at then where[#where + 1] = "the " .. fname(x) end end
    table.sort(where)
    if A.RUMOURS.trace and h.traced == nil then
        local chance = A.RumourTraceChance(r.by and r.by.disc)
        local roll = A.Roll100 and A.Roll100("rumour|trace|" .. s(r.id) .. "|player") or 100
        h.traced = roll <= chance
        log("TRACE " .. r.id .. " by the commander's people: chance " .. chance .. ", rolled " .. roll
            .. (h.traced and (" - TRACED to the agents of " .. fname(r.origin)) or " - not traced"))
        if h.traced then r.chain[#r.chain + 1] = { who = "the commander", t = t, how = "traced it to " .. fname(r.origin) } end
    end
    local body = "Word is going around among " .. ((#where > 0) and table.concat(where, " and ") or "other realms") .. " that "
        .. lower1(A.RumourStory(r.said)) .. "."
        .. ((h.traced == true) and (" Our contacts traced it to the agents of " .. fname(r.origin) .. ".") or " Nobody we can reach knows who started it.")
    local sp = A.Voice and A.VoiceSeniorOfficer and A.VoiceSeniorOfficer()
    if A.Voice and sp then   -- CLAUDE VOICE-ALL V4: your second-in-command tells you what is being said about you
        local facts = { "Word is going around among " .. ((#where > 0) and table.concat(where, " and ") or "other realms") .. " about the commander.",
                        "What they say: " .. lower1(A.RumourStory(r.said)) .. "." }
        facts[#facts + 1] = (h.traced == true) and ("Your people traced it to the agents of " .. fname(r.origin) .. ".") or "Nobody your people can reach knows who started it."
        A.Voice({ family = "rumour", speaker = sp, facts = facts, brief = "Talk about your commander is going around the realms, and you are telling them what is said.",
            plain = { title = "TALK ABOUT YOU", body = body, sender = "Your officers" }, record = body, sender = sp.name, cmdid = "rumour_" .. s(r.id),
            key = "rumour_heard|" .. s(r.id) })
    elseif AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "TALK ABOUT YOU", sender = "Your officers",
            priority = "normal", cmdid = "rumour_" .. s(r.id), body = body }) end)
    end
    log("HEARD " .. r.id .. " by the commander: talk about him among " .. table.concat(where, ", ") .. ((h.traced == true) and " (traced)" or ""))
    return body
end

-- ---------------------------------------------------------------- the accused's council: the talk about it, and the trace
-- called from ClaimsCouncilBlock (aic_claims.lua, already on the council plan): lines for realm `fac`, or nil
function A.RumoursCouncilLines(fac, t)
    if not A.RUMOURS.on then return nil end
    t = tonumber(t) or now()
    local L = {}
    for _, r in ipairs(A._rumours.list or {}) do
        local h = r.heard and r.heard[fac]
        if h and h.at and h.accused and t - (tonumber(r.t) or t) <= A.RUMOURS_K.holdS then
            local where = {}
            for f, x in pairs(r.heard) do if not x.accused and x.at then where[#where + 1] = fname(f) end end
            table.sort(where)
            local who = "nobody knows who started it"
            if A.RUMOURS.trace and h.traced == nil then
                local chance = A.RumourTraceChance(r.by and r.by.disc)
                local roll = A.Roll100 and A.Roll100("rumour|trace|" .. s(r.id) .. "|" .. fac) or 100
                h.traced = roll <= chance
                log("TRACE " .. r.id .. " by " .. fname(fac) .. ": chance " .. chance .. ", rolled " .. roll .. (h.traced and " - TRACED to " .. s(r.by and r.by.name) or " - not traced"))
                if h.traced then A.RumourTraced(r, fac) end
                save()
            end
            if h.traced then
                who = (r.origin and r.origin ~= "commander") and ("your people traced it to the agents of " .. fname(r.origin))
                    or ("your people traced it to " .. s(r.by and r.by.name) .. ", an officer of the commander's fleet")
            end
            L[#L + 1] = "- talk among the " .. ((#where > 0) and table.concat(where, " and ") or "people") .. ": \"" .. A.RumourStory(r.said)
                .. "\" (" .. who .. ")"
        end
    end
    if #L == 0 then return nil end
    return "\nTALK ABOUT YOUR REALM GOING AROUND OTHER REALMS (it is talk, not your record; whether to answer it is yours):\n" .. table.concat(L, "\n")
end

-- traced: the representative tells the commander in person; trust and belief fall (the claims engine's caught count)
function A.RumourTraced(r, fac)
    if r.origin and r.origin ~= "commander" then return A.RumourTracedRealm(r, fac) end   -- W1c: a realm's agents, not his officer
    A._claims = A._claims or { list = {}, seq = 0, caught = {}, doubted = {} }
    A._claims.caught = A._claims.caught or {}
    A._claims.caught[fac] = (tonumber(A._claims.caught[fac]) or 0) + 1
    if A.ClaimsSave then pcall(A.ClaimsSave) end
    r.chain[#r.chain + 1] = { who = fac, realm = true, t = now(), how = "traced it to " .. s(r.by and r.by.name) }
    local body = "Our people traced the talk about us - \"" .. A.RumourStory(r.said) .. "\" - to " .. s(r.by and r.by.name)
        .. ", one of your officers. We will remember who spreads lies about us."
    if A.Voice and A.VoiceRealmSpeaker then   -- CLAUDE VOICE-ALL V4: the realm's representative tells you they traced the lie to your officer
        local sp = A.VoiceRealmSpeaker(fac, fname(fac))
        A.Voice({ family = "rumour", speaker = sp,
            facts = { "Talk about your realm was going around: \"" .. A.RumourStory(r.said) .. "\"", "Your people traced it to " .. s(r.by and r.by.name) .. ", one of the commander's officers.",
                      "Your realm will remember who spreads lies about it, and believes the commander's word less now." },
            brief = "You have traced a lie about your realm to one of the commander's own officers, and you are telling the commander so.",
            plain = { title = "TRACED - " .. fname(fac), body = body, sender = fname(fac) }, record = body, sender = sp.name .. ", " .. fname(fac),
            priority = "high", cmdid = "rumour_" .. s(r.id), key = "rumour_traced|" .. s(r.id) .. "|" .. s(fac) })
    elseif AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "TRACED - " .. fname(fac),
            sender = fname(fac), priority = "high", cmdid = "rumour_" .. s(r.id), body = body }) end)
    end
    log("TRACED " .. r.id .. ": " .. fname(fac) .. " named " .. s(r.by and r.by.name) .. " - they believe the commander's word less now (caught "
        .. A._claims.caught[fac] .. ")")
end

-- ---------------------------------------------------------------- INTEL > WHAT YOU TOLD: what your officers spread (player-facing)
-- Fog of war: the commander knows the story he ordered, who took it on, where that officer spread it, and - only if a realm told him
-- so (the TRACED transmission) - that it was traced. Never who believed it, how hard it pressed, or that the accused has heard.
function A.RumoursSpreadRows(list, t)
    local rows = {}
    t = tonumber(t) or now()
    for i = #(list or {}), 1, -1 do
        local r = list[i]
        if type(r) == "table" and (r.origin == nil or r.origin == "commander") then   -- W1c: only the stories HE ordered
            local age = math.max(0, t - (tonumber(r.t) or t))
            local aud, tracedBy = {}, nil
            for f, h in pairs(r.heard or {}) do
                if h.accused then
                    if h.traced == true then tracedBy = fname(f) end
                else aud[#aud + 1] = fname(f) end
            end
            table.sort(aud)
            local state, col = "SPREADING", "accent"
            if tracedBy then state, col = "TRACED BY " .. string.upper(tracedBy), "bad"
            elseif age > A.RUMOURS_K.holdS then state, col = "OLD NEWS", "dim" end
            rows[#rows + 1] = { id = tostring(r.id or "?"), ago = (A.TimeAgo and A.TimeAgo(age / 3600)) or (math.floor(age / 3600) .. " h ago"),
                by = s(r.by and r.by.name or "an officer"), among = (#aud > 0) and table.concat(aud, " and ") or "nobody yet",
                story = A.RumourStory(r.said), about = fname(r.about), state = state, col = col }
        end
    end
    return rows
end

-- ---------------------------------------------------------------- DEBUG > RUMOURS rows
function A.RumoursDebugRows()
    local rows = {}
    for i = #(A._rumours.list or {}), 1, -1 do
        local r = A._rumours.list[i]
        local path = {}
        for _, c in ipairs(r.chain or {}) do path[#path + 1] = c.realm and (fname(c.who) .. (c.how and (" (" .. c.how .. ")") or "")) or s(c.who) end
        local heard = {}
        for f, h in pairs(r.heard or {}) do
            local w
            if not h.at then w = fname(f) .. " not yet (due in " .. math.max(0, math.floor(((tonumber(h.due) or 0) - now()) / 60)) .. " min)"
            elseif h.accused then
                w = fname(f) .. " heard the talk about itself" .. ((h.traced == true and (" and TRACED it to " .. s(r.by and r.by.name)))
                    or (h.traced == false and ", traced nothing") or ", has not sat on it yet")
            else w = fname(f) .. " heard it (" .. (h.fits and "fits the record" or "nothing on record fits") .. ", pressed its council " .. s(h.press) .. relWords(h.rel) .. ")" end
            heard[#heard + 1] = w
        end
        table.sort(heard)
        rows[#rows + 1] = { id = r.id, about = fname(r.about), sev = r.sev, said = A.RumourStory(r.said), by = r.by and r.by.name or "?",
            disc = r.by and r.by.disc, path = table.concat(path, " > "), heard = table.concat(heard, "; "), t = r.t }
    end
    return rows
end


-- ================================================================ W2 PUBLIC OPINION (Ken 2026-11-06 G1, DEC-123: "I need you to
-- consider the circumstances and weigh the options ... something that makes sense" - decided by Claude, recorded in the ledger)
-- A realm's PEOPLE hear the talk; citizens believe easily (60%, +20 when the accused's record fits, -20 when it does not); a believed
-- story sours their opinion of the accused by 12 x its severity. Opinion runs -100..+100 and halves in a day without new talk, so one
-- rumour fades. Held past -40 (or +40) for 6 hours it presses that realm's council - by 20 x the people's VOICE, which depends on how
-- the realm is governed: elected or community governments 1.0, companies, faiths, clans and the Queendom 0.6, autocrats, castes,
-- security states, bureaucracies and pirates 0.3, the Xenon and the Kha'ak none. Every 6 hours while it holds, never more.
-- SETTINGS > POLITICAL > ESPIONAGE "How much the people sway a council": BY THE REALM'S NATURE* / EQUALLY (0.6 each) / NOT AT ALL.
A.OPINION = A.OPINION or {}
if A.OPINION.mode == nil then A.OPINION.mode = 1 end   -- 1 BY THE REALM'S NATURE, 2 EQUALLY, 0 NOT AT ALL
A.OPINION_K = { half = 86400, sway = 40, holdS = 21600, press = 20, believe = 60, fit = 20, per = 12, keep = 24,
    giftKeep = 0.25, giftKeepCap = 5 }   -- GIFT-FADE-1: a quarter of a gift's goodwill lasts, at most +5 with one realm
local VOICE = { argon = 1.0, antigone = 1.0, hatikvah = 1.0, pioneers = 1.0,
    teladi = 0.6, holyorder = 0.6, freesplit = 0.6, boron = 0.6,
    paranid = 0.3, split = 0.3, terran = 0.3, ministry = 0.3, fallensplit = 0.3, scaleplate = 0.3, buccaneers = 0.3,
    loanshark = 0.3, scavenger = 0.3, yaki = 0.3, xenon = 0, khaak = 0 }
function A.OpinionVoice(fac)
    local m = tonumber(A.OPINION.mode) or 1
    if m == 0 then return 0 end
    local v = VOICE[tostring(fac or "")]
    if v == 0 then return 0 end
    if m == 2 then return 0.6 end
    return v or 0.6
end
local OTOKEN = "aic_opinion"
A._opinion = A._opinion or { m = {} }
local function osave()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.m = 1, A._opinion.m
    A.StoreCard(OTOKEN, c)
end
function A.OpinionHydrate()
    if A._opinionHydrated or not A.LoadCard then return end
    A._opinionHydrated = true
    A.LoadCard(OTOKEN, function(card)
        if type(card) == "table" and type(card.m) == "table" then
            for f, row in pairs(card.m) do
                A._opinion.m[f] = A._opinion.m[f] or {}
                for about, rec in pairs(type(row) == "table" and row or {}) do
                    if A._opinion.m[f][about] == nil then A._opinion.m[f][about] = rec end
                end
            end
        end
        log("public opinion restored")
    end)
end
-- pure: opinion after dt seconds without new talk (halves in OPINION_K.half)
function A.OpinionDecay(v, dt)
    v, dt = tonumber(v) or 0, math.max(0, tonumber(dt) or 0)
    local out = v * (0.5 ^ (dt / A.OPINION_K.half))
    if math.abs(out) < 1 then out = 0 end
    return out
end
-- GIFT-FADE-1 (Ken 2026-11-14, DEC-196): a gift's goodwill fades like talk, but a quarter of it lasts - r.keep, which never decays,
-- at most +5 with one realm. SETTINGS > SOCIAL > WORLD "A gift's goodwill" PART OF IT LASTS* / FADES AWAY (A.PATRON.lasting).
local function keepOf(r)
    if type(r) ~= "table" or tonumber((A.PATRON or {}).lasting) == 0 then return 0 end
    return tonumber(r.keep) or 0
end
A.OpinionKeepOf = keepOf
-- pure: a record's opinion now - the faded part plus the lasting part of gifts, clamped -100..100
function A.OpinionNow(r, t)
    if type(r) ~= "table" then return 0 end
    t = tonumber(t) or now()
    local v = A.OpinionDecay(r.v, t - (tonumber(r.t) or t)) + keepOf(r)
    return math.max(-100, math.min(100, v))
end
local function orec(f, about, t)
    A._opinion.m[f] = A._opinion.m[f] or {}
    local r = A._opinion.m[f][about]
    if not r then r = { v = 0, t = t }; A._opinion.m[f][about] = r end
    r.v = A.OpinionDecay(r.v, t - (tonumber(r.t) or t)); r.t = t
    return r
end
-- a realm's people hear a story about `about` (RumoursTick, on delivery): one roll for the people, the house dice
function A.OpinionHear(f, about, sev, fits, id, t)
    if A.OpinionVoice(f) <= 0 or f == about then return nil end
    t = tonumber(t) or now()
    local chance = A.OPINION_K.believe + (fits and A.OPINION_K.fit or -A.OPINION_K.fit)
    local roll = A.Roll100 and A.Roll100("opinion|" .. s(id) .. "|" .. s(f)) or 50
    local r = orec(f, about, t)
    local believed = roll <= chance
    if believed then r.v = math.max(-100, r.v - A.OPINION_K.per * (tonumber(sev) or 1)) end
    if math.abs(r.v + keepOf(r)) >= A.OPINION_K.sway then r.since = r.since or t else r.since = nil end
    osave()
    log("OPINION the people of " .. fname(f) .. (believed and " BELIEVE" or " do not believe") .. " " .. s(id) .. " about " .. fname(about)
        .. " (chance " .. chance .. ", rolled " .. roll .. ") - opinion " .. math.floor(r.v))
    return believed, r.v
end
-- POPULARITY S1 (Ken 2026-11-06): a recorded DEED moves a realm's people with no belief roll - the engine said it happened (a
-- gift landed: aic_patronage.lua GiftDone). Up or down, clamped to -100..100; it fades like talk does.
function A.OpinionDeed(f, about, delta, why, t)
    if A.OpinionVoice(f) <= 0 or f == about then return nil end
    t = tonumber(t) or now()
    delta = tonumber(delta) or 0
    local r = orec(f, about, t)
    r.v = math.max(-100, math.min(100, r.v + delta))
    r.src, r.why = "deed", s(why):sub(1, 120)
    if math.abs(r.v + keepOf(r)) >= A.OPINION_K.sway then r.since = r.since or t else r.since = nil end
    osave()
    log("OPINION the people of " .. fname(f) .. ((delta >= 0) and " warm to " or " sour on ") .. fname(about) .. " by " .. math.abs(delta)
        .. " (" .. s(why) .. ") - opinion " .. math.floor(A.OpinionNow(r, t)) .. ((keepOf(r) > 0) and (" (" .. string.format("%.1f", keepOf(r)) .. " lasting)") or ""))
    return A.OpinionNow(r, t)
end
-- GIFT-FADE-1: a landed gift (aic_patronage.lua GiftDone). With PART OF IT LASTS a quarter of its warmth goes to the lasting part,
-- up to the cap with this realm; the rest - all of it once the cap is full, or with FADES AWAY - fades as a deed does. The gift's
-- whole warmth is felt at once either way. -> opinion now, the lasting share this gift added
function A.OpinionGift(f, about, warm, why, t)
    if A.OpinionVoice(f) <= 0 or f == about then return nil, 0 end
    t = tonumber(t) or now()
    warm = tonumber(warm) or 0
    local add = 0
    if warm > 0 and tonumber((A.PATRON or {}).lasting) ~= 0 then
        local r = orec(f, about, t)
        add = math.max(0, math.min(warm * A.OPINION_K.giftKeep, A.OPINION_K.giftKeepCap - (tonumber(r.keep) or 0)))
        r.keep = (tonumber(r.keep) or 0) + add
    end
    return A.OpinionDeed(f, about, warm - add, why, t), add
end
-- the roster pass: opinion fades; held past the line for 6 h, it presses the council (every 6 h while it holds)
function A.OpinionTick(t)
    t = tonumber(t) or now()
    local pressed = 0
    for f, row in pairs(A._opinion.m or {}) do
        for about, r in pairs(row) do
            r.v = A.OpinionDecay(r.v, t - (tonumber(r.t) or t)); r.t = t
            local v = A.OpinionNow(r, t)   -- GIFT-FADE-1: the lasting part of gifts counts toward the line
            if math.abs(v) < A.OPINION_K.sway then r.since = nil
            else
                r.since = r.since or t
                local voice = A.OpinionVoice(f)
                if voice > 0 and t - r.since >= A.OPINION_K.holdS and t - (tonumber(r.pressedAt) or -1e9) >= A.OPINION_K.holdS then
                    local amt = math.floor(A.OPINION_K.press * voice + 0.5)
                    if amt > 0 and A.StratEngage then
                        local okE, adm = pcall(A.StratEngage, f, amt, "your people have turned " .. ((v < 0) and "against " or "toward ") .. fname(about)
                            .. " (public opinion " .. math.floor(v) .. ", held " .. math.floor((t - r.since) / 3600) .. " h)")
                        if okE and adm == true then   -- CF19: cooldown and count only when the council took it
                            r.pressedAt = t
                            pressed = pressed + 1
                            log("OPINION presses the " .. fname(f) .. " council " .. amt .. " (voice " .. voice .. "): its people "
                                .. ((v < 0) and "against " or "toward ") .. fname(about) .. " at " .. math.floor(v))
                        else
                            log("OPINION of the " .. fname(f) .. " about " .. fname(about) .. " at " .. math.floor(v) .. " - their council did not take the pressure")
                        end
                    end
                end
            end
            if r.v == 0 and (tonumber(r.keep) or 0) <= 0 then row[about] = nil end   -- a lasting part is kept even while it is switched off
        end
    end
    if pressed > 0 then osave() end
    return pressed
end
-- what a council reads about its own people's mood (ClaimsCouncilBlock appends it)
function A.OpinionCouncilLines(fac, t)
    if A.OpinionVoice(fac) <= 0 then return nil end
    t = tonumber(t) or now()
    local L = {}
    for about, r in pairs((A._opinion.m or {})[fac] or {}) do
        local v = A.OpinionNow(r, t)
        if math.abs(v) >= 20 then
            L[#L + 1] = "- your people are " .. ((v <= -60) and "furious with " or ((v < 0) and "turning against " or "warming to ")) .. fname(about)
                .. ((r.src == "deed") and " (from what was done for them)" or " (from talk going around, not your record)")
        end
    end
    if #L == 0 then return nil end
    table.sort(L)
    return "\nYOUR PEOPLE'S MOOD (what your citizens have come to believe; how much it weighs is your council's to judge):\n" .. table.concat(L, "\n")
end
function A.OpinionDebugRows(t)
    t = tonumber(t) or now()
    local rows = {}
    for f, row in pairs(A._opinion.m or {}) do
        for about, r in pairs(row) do
            local v = A.OpinionNow(r, t)
            rows[#rows + 1] = { who = fname(f), about = fname(about), v = math.floor(v), voice = A.OpinionVoice(f),
                held = r.since and math.floor((t - r.since) / 3600) or nil }
        end
    end
    table.sort(rows, function(a, b) return a.v < b.v end)
    return rows
end
if A.GuardStore then A.GuardStore(OTOKEN, osave, A.OpinionHydrate) end

if A.GuardStore then A.GuardStore(TOKEN, save, A.RumoursHydrate) end
if RegisterEvent then
    RegisterEvent("AIChat.rumour_relation_result", function(_, p)
        local ok, e = pcall(A.RumourRelationResult, p)
        if not ok then log("relation answer failed: " .. tostring(e)) end
    end)
end
log("aic_rumours.lua loaded")
