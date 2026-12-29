-- aic_rivals.lua - #698 RECURRING RIVAL OFFICERS, slice R1 (Research Gate "Recurring rival officers - persistent enemy
-- careers, vendettas and manhunts", GH #39; category 2 of the ROI breakdown). "Create no special rival": a rival is a
-- REAL enemy captain - known by his seed, never by his name or hull - whom the battle chronicle (aic_battles, SPEC-626)
-- recorded as an ace in two or more real battles the player's fleet fought, on a side hostile to the player. Each
-- encounter is recorded once (battle id); at the second the rivalry is declared, Fleet Intelligence reports it with the
-- battles by name, the player's officers who fought in them remember him, and every officer's prompt lists the known
-- enemy officers ONLY with their recorded encounters. R2 (#698e): a battle that took his ship down with him closes the
-- rivalry (Fleet Intelligence: RIVAL DOWN); his own faction's people know their captain's record against the player,
-- and he knows his own. Later: bounty/manhunt on the exact live officer.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][RIVALS] " .. tostring(m)) end end

A.RIVALS = { MIN = 2, KEEP = 12, ENC_KEEP = 6 }
-- FEUDS (Ken 2026-11-08 "Rivals should be ai-ai as well"): rivals between OTHER realms' captains, from the same chronicle aces
A.FEUDS = A.FEUDS or {}
if A.FEUDS.on == nil then A.FEUDS.on = true end   -- SETTINGS MILITARY > TRACKING "Feuds between other realms' captains"
A.FEUDS.MIN, A.FEUDS.KEEP, A.FEUDS.MET_KEEP = 2, 16, 48
A._rivals = A._rivals or { list = {} }   -- seed -> { n, fac, ship, enc = { {bid, sec, k, mine = {seeds}} }, rival = day }
local TOKEN = "aic_rivals"
local ALWAYS_HOSTILE = { xenon = true, khaak = true }
-- #85 review: his realm as the player reads it - r.fac is the battle record's raw true-owner id (aic_battles), and the line is the
-- body of the RIVAL / RIVAL DOWN comms: never the id ("Captain X (split)")
local function realm(id)
    if A.FacDisplay then return A.FacDisplay(nil, id, "an unknown realm") end
    return (A.FactionName and A.FactionName(id)) or "an unknown realm"
end

-- pure: is this faction hostile to the player in the game's own relation table? (X4's hostile band: <= -0.1)
function A.RivalHostile(fac, rels)
    fac = tostring(fac or "")
    if ALWAYS_HOSTILE[fac] then return true end
    for _, r in ipairs(type(rels) == "table" and rels or {}) do
        if (r.subject == "player" and r.object == fac) or (r.object == "player" and r.subject == fac) then
            return (tonumber(r.relation) or 0) <= -0.1
        end
    end
    return false
end

-- pure: one closed battle -> the enemy aces it adds an encounter for, and those who just became rivals
-- (the player's fleet must have fought: it lost or destroyed ships in that battle)
function A.RivalsFromBattle(ledger, b, rels, day)
    ledger = type(ledger) == "table" and ledger or { list = {} }
    ledger.list = ledger.list or {}
    local became = {}
    if type(b) ~= "table" or not b.id then return became end
    if A.TRACK_CFG and A.TRACK_CFG.ai == false then return became end   -- #729 enemy officers are not tracked
    local fought = ((b.lost and tonumber(b.lost.player)) or 0) + ((b.kill and tonumber(b.kill.player)) or 0) > 0
    if not fought then return became end
    local mine = {}
    for _, a in ipairs(b.aces or {}) do if a.fac == "player" and a.seed and a.seed ~= "" then mine[#mine + 1] = a.seed end end
    for _, a in ipairs(b.aces or {}) do
        if a.fac ~= "player" and a.seed and a.seed ~= "" and A.RivalHostile(a.fac, rels) then
            local r = ledger.list[a.seed] or { n = a.cap, fac = a.fac, ship = a.ship, enc = {} }
            local seen = false
            for _, e in ipairs(r.enc) do if e.bid == b.id then seen = true end end
            if not seen then
                r.n, r.fac, r.ship = (a.cap ~= "" and a.cap) or r.n, a.fac, (a.ship ~= "" and a.ship) or r.ship   -- he follows his seed
                table.insert(r.enc, 1, { bid = b.id, sec = b.sec, k = tonumber(a.n) or 0, pk = tonumber(a.pk) or 0, ours = (b.lost and tonumber(b.lost.player)) or 0, mine = mine })
                while #r.enc > A.RIVALS.ENC_KEEP do table.remove(r.enc) end
                if not r.rival and #r.enc >= A.RIVALS.MIN then r.rival = tonumber(day) or 0; became[#became + 1] = a.seed end
                r.last = tonumber(day) or 0   -- #729 when we last met him (the cap drops the longest-unseen first)
                ledger.list[a.seed] = r
            end
        end
    end
    -- #729 RIVALS.KEEP was declared (12) and never enforced: the ledger grew without bound. Now it is the setting.
    if A.TrackPruneRivals then A.TrackPruneRivals(ledger, A.RIVALS.KEEP) end
    return became
end

-- pure: a battle's name as the player's side named it (the chronicler names it after the battle closes)
local function battleName(bid, sec, list)
    for _, b in ipairs(type(list) == "table" and list or {}) do
        if b.id == bid then return (b.names and b.names.player) or ("the battle in " .. tostring(sec)) end
    end
    return "the battle in " .. tostring(sec)
end
-- pure: his title, if his own faction promoted him (SPEC-626 V4 AI promotions, keyed by seed)
local function title(seed)
    local ri = A._battles and A._battles.ranks and A._battles.ranks[seed]
    return (ri and A.AI_LADDER and A.AI_LADDER[ri]) or "Captain"
end
-- pure: are two realms at each other's throats? (the councils' own relation picture - live census, or the stored wars meanwhile)
local function feudHostile(fa, fb, pics)
    if fa == fb or fa == "" or fb == "" or fa == "player" or fb == "player" then return false end
    if ALWAYS_HOSTILE[fa] or ALWAYS_HOSTILE[fb] then return true end
    for _, pair in ipairs({ { fa, fb }, { fb, fa } }) do
        local p = type(pics) == "table" and pics[pair[1]]
        local r = type(p) == "table" and type(p.rels) == "table" and tonumber(p.rels[pair[2]])
        if r then return r <= -0.1 end
    end
    return false
end
local function feudSide(a) return { seed = tostring(a.seed), n = tostring(a.cap or ""), fac = tostring(a.fac or ""), ship = tostring(a.ship or "") } end
-- pure: one closed battle -> the pairs of hostile aces it adds a meeting for, and the pairs that just became feuds.
-- feuds = { [seedA|seedB] = { a, b, met = { bid... }, since = hour, last = hour, dead = {...} } } (seeds sorted)
function A.FeudsFromBattle(feuds, b, pics, hour)
    local became = {}
    if A.FEUDS.on == false or type(feuds) ~= "table" or type(b) ~= "table" or not b.id then return became end
    if A.TRACK_CFG and A.TRACK_CFG.ai == false then return became end   -- #729 enemy officers are not tracked
    hour = tonumber(b.hour) or tonumber(hour) or 0
    local aces = {}
    for _, a in ipairs(b.aces or {}) do
        if a.fac ~= "player" and tostring(a.seed or "") ~= "" and tostring(a.cap or "") ~= "" then aces[#aces + 1] = a end
    end
    for i = 1, #aces do
        for j = i + 1, #aces do
            local x, y = aces[i], aces[j]
            if feudHostile(tostring(x.fac), tostring(y.fac), pics) then
                if tostring(y.seed) < tostring(x.seed) then x, y = y, x end
                local key = tostring(x.seed) .. "|" .. tostring(y.seed)
                local f = feuds[key] or { met = {} }
                local seen = false
                for _, m in ipairs(f.met) do if m == b.id then seen = true end end
                if not seen and not f.dead then
                    f.a, f.b = feudSide(x), feudSide(y)   -- they follow their seeds through new ships
                    table.insert(f.met, 1, b.id)
                    while #f.met > A.RIVALS.ENC_KEEP do table.remove(f.met) end
                    f.last = hour
                    if not f.since and #f.met >= A.FEUDS.MIN then f.since = hour; became[#became + 1] = key end
                    feuds[key] = f
                end
            end
        end
    end
    -- bounded: meetings that never became a feud go first (longest unseen), then the longest-ended feuds
    local n, list = 0, {}
    for k, f in pairs(feuds) do n = n + 1; list[#list + 1] = { k = k, f = f } end
    if n > A.FEUDS.MET_KEEP then
        table.sort(list, function(p, q)
            local pf, qf = p.f.since and 1 or 0, q.f.since and 1 or 0
            if pf ~= qf then return pf < qf end
            return (tonumber(p.f.last) or 0) < (tonumber(q.f.last) or 0)
        end)
        for i = 1, n - A.FEUDS.MET_KEEP do feuds[list[i].k] = nil end
    end
    return became
end
-- pure: a battle's dead -> the feuds it ended (who fell, and whether his rival brought him down)
function A.FeudsDeaths(feuds, b)
    local ended = {}
    if type(feuds) ~= "table" or type(b) ~= "table" then return ended end
    for _, d in ipairs(b.dead or {}) do
        for key, f in pairs(feuds) do
            if f.since and not f.dead and (f.a.seed == tostring(d.seed) or f.b.seed == tostring(d.seed)) then
                local fell, other = (f.a.seed == tostring(d.seed)) and f.a or f.b, (f.a.seed == tostring(d.seed)) and f.b or f.a
                f.dead = { seed = fell.seed, hour = tonumber(b.hour) or 0, sec = b.sec, byRival = tostring(d.byseed or "") == other.seed }
                ended[#ended + 1] = key
            end
        end
    end
    return ended
end
-- pure: the paper's events for the feuds (public: the battles they met in are news). -> { { k, u, a, b, d, feud, head, body } }
function A.FeudPressEvents(feuds)
    local out = {}
    if A.FEUDS.on == false then return out end
    -- live #1108b460: the rivals store loads on an officer's prompt or a closed battle - the paper reads it first, so it asks (the
    -- card answers on a later draw; the feuds' own backfill retries until the chronicle is in, as the officers' block does)
    if not feuds then
        if A.BattlesHydrate then pcall(A.BattlesHydrate) end
        if not A._rivals.feudsBackfilled then A._rivalsHydrated = nil end
        if A.RivalsHydrate then pcall(A.RivalsHydrate) end
    end
    for key, f in pairs(type(feuds) == "table" and feuds or (A._rivals.feuds or {})) do
        if f.since then
            local fa, fb = realm(f.a.fac), realm(f.b.fac)
            out[#out + 1] = { k = "feud", u = "feud", vis = "public", to = "feud", a = f.a.fac, b = f.b.fac, d = f.since, feud = key,
                head = "A feud: " .. title(f.a.seed) .. " " .. f.a.n .. " and " .. title(f.b.seed) .. " " .. f.b.n,
                -- CODEX ENG5: the body uses the same recorded grades as its public headline.
                body = title(f.a.seed) .. " " .. f.a.n .. " (" .. fa .. "), commanding the " .. f.a.ship .. ", and " .. title(f.b.seed) .. " " .. f.b.n .. " (" .. fb .. "), commanding the " .. f.b.ship
                    .. ", have met in " .. #f.met .. " battles." }
            if f.dead then
                local fell, other = (f.dead.seed == f.a.seed) and f.a or f.b, (f.dead.seed == f.a.seed) and f.b or f.a
                out[#out + 1] = { k = "feud", u = "feud_down", vis = "public", to = "feud_down", a = fell.fac, b = other.fac, d = f.dead.hour, feud = key,
                    head = title(fell.seed) .. " " .. fell.n .. (f.dead.byRival and (" falls to his rival " .. other.n) or " is lost - the feud ends"),
                    body = title(fell.seed) .. " " .. fell.n .. " of " .. realm(fell.fac) .. " went down " .. ((f.dead.sec and f.dead.sec ~= "") and ("in " .. f.dead.sec .. ", ") or "")
                        .. (f.dead.byRival and ("brought down by " .. title(other.seed) .. " " .. other.n .. " of " .. realm(other.fac) .. ", whom they had met in " .. #f.met .. " battles.")
                            or ("ending the feud with the " .. realm(other.fac) .. "'s " .. other.n .. ".")) }
            end
        end
    end
    table.sort(out, function(p, q) return (tonumber(p.d) or 0) < (tonumber(q.d) or 0) end)
    return out
end
local function feudPics() return (A.ClaimPics and A.ClaimPics()) or A._strat or {} end

-- pure: what the record holds on him - the battles by name, his kills, how many of them were the player's ships
local function record(r, list)
    local bs, kills, pk = {}, 0, 0
    for _, e in ipairs(r.enc or {}) do
        bs[#bs + 1] = battleName(e.bid, e.sec, list)
        kills, pk = kills + (tonumber(e.k) or 0), pk + (tonumber(e.pk) or 0)
    end
    return bs, kills, pk
end
local function deathNote(r, list)
    if type(r.dead) ~= "table" then return "" end
    return " - killed when the " .. tostring(r.dead.ship ~= "" and r.dead.ship or r.ship) .. " was destroyed in " .. battleName(r.dead.bid, r.dead.sec, list)
        .. ((r.dead.byfac == "player" and (r.dead.byship or "") ~= "") and (", brought down by our " .. r.dead.byship) or "")
end
-- pure: one rival as the record has him (the player's side speaking)
function A.RivalLine(seed, r, list)
    local bs, kills, pk = record(r, list)
    return title(seed) .. " " .. tostring(r.n) .. " (" .. realm(r.fac) .. "), " .. (r.dead and "commanding the " or "last seen commanding the ") .. tostring(r.ship)
        .. ": " .. #(r.enc or {}) .. " battles against us (" .. table.concat(bs, "; ") .. "), " .. kills .. " kill(s) of his own"
        .. (pk > 0 and (", " .. pk .. " of them our ships") or "") .. deathNote(r, list)
end

-- pure: the battle took him down with his ship -> the rivalries (and plain encounters) it closes
function A.RivalsDeaths(ledger, b)
    local closed = {}
    if type(ledger) ~= "table" or type(ledger.list) ~= "table" or type(b) ~= "table" then return closed end
    for _, d in ipairs(b.dead or {}) do
        local r = d.seed and ledger.list[d.seed]
        if r and not r.dead then
            r.dead = { bid = b.id, sec = b.sec, ship = d.ship or "", byfac = d.byfac or "", byseed = d.byseed or "", byship = d.byship or "" }
            if r.rival then closed[#closed + 1] = d.seed end
        end
    end
    return closed
end

-- pure: the line a FOREIGN speaker of faction fac carries - his own record if he is the rival, else his comrades'
function A.RivalsFactionLine(fac, seed, ledger, list)
    if not ledger then   -- live: hydrate as the officers' block does
        if A.BattlesHydrate then pcall(A.BattlesHydrate) end
        if not A._rivals.backfilled then A._rivalsHydrated = nil end
        A.RivalsHydrate()
    end
    ledger = ledger or A._rivals
    list = list or (A._battles and A._battles.list)
    fac, seed = tostring(fac or ""), tostring(seed or "")
    if fac == "" or fac == "player" then return "" end
    local own, others = nil, {}
    for s, r in pairs(type(ledger) == "table" and ledger.list or {}) do
        if r.rival and r.fac == fac then
            local bs, kills, pk = record(r, list)
            local facts = #(r.enc or {}) .. " battle(s) against the player's fleet (" .. table.concat(bs, "; ") .. "), " .. kills
                .. " kill(s)" .. (pk > 0 and (", " .. pk .. " of them the player's ships") or "")
            if s == seed and not r.dead then
                own = " YOUR OWN RECORD AGAINST THE PLAYER (it happened): commanding the " .. tostring(r.ship) .. ", " .. facts
                    .. ". The player's people know your name. Speak of it only from this record."
            elseif #others < 3 then
                others[#others + 1] = title(s) .. " " .. tostring(r.n) .. " of the " .. tostring(r.ship) .. ": " .. facts .. deathNote(r, list)
            end
        end
    end
    local out = own or ""
    if #others > 0 then
        out = out .. " YOUR FACTION'S OFFICERS THE PLAYER KEEPS MEETING (the record): " .. table.concat(others, "; ")
            .. ". Speak of them only from this record."
    end
    return out
end

-- the prompt block for the player's officers: who they are, and ONLY what happened
function A.RivalsPromptBlock(ledger, list, max)
    if not ledger then   -- live: the first officer prompt hydrates both, and retries the backfill until the chronicle is in
        if A.BattlesHydrate then pcall(A.BattlesHydrate) end
        if not A._rivals.backfilled then A._rivalsHydrated = nil end
        A.RivalsHydrate()
    end
    ledger = ledger or A._rivals
    list = list or (A._battles and A._battles.list)
    local out = {}
    for seed, r in pairs(type(ledger) == "table" and ledger.list or {}) do
        if r.rival then out[#out + 1] = A.RivalLine(seed, r, list) end
        if #out >= (max or 4) then break end
    end
    if #out == 0 then return "" end
    return " KNOWN ENEMY OFFICERS (the fleet's record - these encounters happened, nothing else): " .. table.concat(out, "; ")
        .. ". Speak of them only from this record."
end

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list = 1, A._rivals.list
    c.feuds = A._rivals.feuds   -- FEUDS (Ken 2026-11-08)
    A.StoreCard(TOKEN, c)
end
function A.RivalsHydrate()
    if A._rivalsHydrated or not A.LoadCard then return end
    A._rivalsHydrated = true
    A.LoadCard(TOKEN, function(card)
        if type(card) == "table" and type(card.list) == "table" then
            for s, r in pairs(card.list) do if A._rivals.list[s] == nil then A._rivals.list[s] = r end end
        end
        A._rivals.feuds = A._rivals.feuds or {}
        if type(card) == "table" and type(card.feuds) == "table" then
            for k, f in pairs(card.feuds) do if A._rivals.feuds[k] == nil then A._rivals.feuds[k] = f end end
        end
        -- FEUDS: the battles already in the chronicle count once (their own flag: saves backfilled before feuds existed)
        if not A._rivals.feudsBackfilled and #((A._battles and A._battles.list) or {}) > 0 then
            A._rivals.feudsBackfilled = true
            local nf, pics = 0, feudPics()
            for _, b in ipairs((A._battles and A._battles.list) or {}) do
                nf = nf + #A.FeudsFromBattle(A._rivals.feuds, b, pics)
                A.FeudsDeaths(A._rivals.feuds, b)
            end
            local met = 0
            for _ in pairs(A._rivals.feuds) do met = met + 1 end
            log("feuds backfilled from " .. #((A._battles and A._battles.list) or {}) .. " recorded battle(s): pairs of hostile aces met "
                .. met .. ", feud(s) " .. nf .. ((A.FEUDS.on == false) and " (feuds are switched off)" or ""))
            save()
        end
        -- the battles already in the chronicle count (idempotent by battle id; nothing is announced after the fact)
        if not A._rivals.backfilled and #((A._battles and A._battles.list) or {}) > 0 then   -- the chronicle must be loaded
            A._rivals.backfilled = true
            local n, fought, aces = 0, 0, 0
            for _, b in ipairs((A._battles and A._battles.list) or {}) do
                if ((b.lost and tonumber(b.lost.player)) or 0) + ((b.kill and tonumber(b.kill.player)) or 0) > 0 then
                    fought = fought + 1
                    for _, a in ipairs(b.aces or {}) do if a.fac ~= "player" and A.RivalHostile(a.fac, A._relCache) then aces = aces + 1 end end
                end
                n = n + #A.RivalsFromBattle(A._rivals, b, A._relCache, (A.GameDay and A.GameDay()) or 0)
                A.RivalsDeaths(A._rivals, b)
            end
            save()
            -- the counts say WHY a zero is a zero (silent success is the house failure mode)
            local enc = 0
            for _ in pairs(A._rivals.list) do enc = enc + 1 end
            log("rivals backfilled from " .. #((A._battles and A._battles.list) or {}) .. " recorded battle(s): the player's fleet fought in "
                .. fought .. ", hostile aces in those " .. aces .. ", enemy officers met " .. enc .. ", rival(s) " .. n)
        end
    end)
end

-- live: a battle closed (aic_battles onBattle)
function A.RivalsOnBattle(b)
    A.RivalsHydrate()
    local day = (A.GameDay and A.GameDay()) or 0
    local became = A.RivalsFromBattle(A._rivals, b, A._relCache, day)
    local fell = A.RivalsDeaths(A._rivals, b)   -- #698e after the encounter is counted: a rival can be declared and fall in one battle
    -- FEUDS (Ken 2026-11-08): the same battle, between other realms' aces; the paper carries them (FeudPressEvents)
    A._rivals.feuds = A._rivals.feuds or {}
    for _, key in ipairs(A.FeudsFromBattle(A._rivals.feuds, b, feudPics(), day)) do
        local f = A._rivals.feuds[key]
        log("FEUD declared: " .. f.a.n .. " (" .. f.a.fac .. ") and " .. f.b.n .. " (" .. f.b.fac .. ") - " .. #f.met .. " battles")
    end
    for _, key in ipairs(A.FeudsDeaths(A._rivals.feuds, b)) do
        local f = A._rivals.feuds[key]
        log("FEUD ended: " .. tostring(f.dead.seed) .. (f.dead.byRival and " brought down by his rival" or " lost in battle") .. " (" .. key .. ")")
    end
    save()
    for _, seed in ipairs(fell) do
        local r = A._rivals.list[seed]
        local line = A.RivalLine(seed, r, A._battles and A._battles.list)
        log("RIVAL down: " .. line)
        -- #705 the captain of ours who brought him down remembers it - the payoff of a vendetta, from the record
        if r.dead and r.dead.byfac == "player" and (r.dead.byseed or "") ~= "" and A.WithCard and A.AddCardFact then
            A.WithCard("npc" .. tostring(r.dead.byseed):gsub("%-", "m"), function(card)
                A.AddCardFact(card, "[rival down] You brought down " .. title(seed) .. " " .. tostring(r.n) .. " (" .. realm(r.fac)
                    .. ") - the enemy officer the fleet kept meeting: " .. line, "game_observed", 15, "career")
            end)
        end
        -- CLAUDE VOICE-ALL V6 (AGENT-WAYS): the second-in-command tells it; the plain line (kept inline: playertextgate follows its body) when nobody is seated
        if not (A.VoicePersonnel and A.VoicePersonnel("RIVAL DOWN - " .. tostring(r.n), "He went down with his ship: " .. line .. ".", "normal", "", nil, nil, "Fleet Intelligence")) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = "RIVAL DOWN - " .. tostring(r.n), sender = "Fleet Intelligence", priority = "normal", cmdid = "",
                body = "He went down with his ship: " .. line .. "." }) end)
        end
        local told = {}
        for _, e in ipairs(r.enc) do
            for _, s in ipairs(e.mine or {}) do
                if not told[s] and A.WithCard and A.AddCardFact then
                    told[s] = true
                    A.WithCard("npc" .. tostring(s):gsub("%-", "m"), function(card)
                        A.AddCardFact(card, "[rival down] " .. line, "game_observed", 14, "report")
                    end)
                end
            end
        end
    end
    for _, seed in ipairs(became) do
        local r = A._rivals.list[seed]
        local line = A.RivalLine(seed, r, A._battles and A._battles.list)
        log("RIVAL declared: " .. line)
        -- CLAUDE VOICE-ALL V6 (AGENT-WAYS): plain line kept inline (playertextgate follows its body)
        if not (A.VoicePersonnel and A.VoicePersonnel("RIVAL - " .. tostring(r.n), "A name we keep meeting: " .. line .. ".", "normal", "", nil, nil, "Fleet Intelligence")) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = "RIVAL - " .. tostring(r.n), sender = "Fleet Intelligence", priority = "normal", cmdid = "",
                body = "A name we keep meeting: " .. line .. "." }) end)
        end
        -- the officers who fought him remember him
        local told = {}
        for _, e in ipairs(r.enc) do
            for _, s in ipairs(e.mine or {}) do
                if not told[s] and A.WithCard and A.AddCardFact then
                    told[s] = true
                    A.WithCard("npc" .. tostring(s):gsub("%-", "m"), function(card)
                        A.AddCardFact(card, "[rival] " .. line, "game_observed", 14, "report")
                    end)
                end
            end
        end
    end
end

log("aic_rivals.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(TOKEN, save, A.RivalsHydrate) end   -- #781 never write before the read
