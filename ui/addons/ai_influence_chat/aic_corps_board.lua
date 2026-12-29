-- aic_corps_board.lua - #877 THE CORPS BOARD, its data (Ken 2026-10-26: "the core, like with the chain of command, right now
-- that whole UI looks kind of bland ... things that the player would want to engage with"; then, on the concept canvas: "build
-- out what you have designed, as faithfully as possible"). Everything here is PURE: the corps store, the roster, the service
-- records, the mentor ledger, the missing-in-action register and the counter-intelligence files go in; what the board shows
-- comes out. aic_corps_ui.lua draws it. Nothing is invented: an empty source draws nothing.
--
--   CorpsOrders     the Orders of the Day - the decisions waiting on the player, most urgent first
--   CorpsLogFeed    the corps log - postings, reliefs, decorations, losses, newest first
--   CorpsLadder     the establishment ladder - the tiers, how far to the next, what it still needs
--   CorpsVitals     the six numbers on the ribbon
--   CorpsStatusOf   what an officer's ship is doing, in a word, with the pip colour
--   CorpsMedallion  the medallion texture (his people's glyph, ringed by the state of his post)
--   CorpsTree       the chart laid out on leaf columns: a parent spans its children, so the lines meet under its centre
--   CorpsBonds      mentors, shipmates and rivals - from the mentor ledger and the posting log, never guessed
--   CorpsFile       the officer file's facts (the card traits arrive async; the line in his voice is cached elsewhere)

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][BOARD] " .. tostring(m)) end end

local RANKS = { "lieutenant", "lieutenant_commander", "commander", "captain", "commodore", "rear_admiral", "admiral" }
local RN = {}
for i, k in ipairs(RANKS) do RN[k] = i end
local NEXT = { lieutenant = "lieutenant_commander", lieutenant_commander = "commander", commander = "captain",
               captain = "commodore", commodore = "rear_admiral", rear_admiral = "admiral" }
local ABBR = { admiral = "ADM", rear_admiral = "RADM", commodore = "CDRE", captain = "CAPT", commander = "CDR",
               lieutenant_commander = "LCDR", lieutenant = "LT" }
A.CORPS_ABBR = ABBR

local function title(rank) return (A.CorpsTitle and A.CorpsTitle(rank)) or tostring(rank) end
-- #85 review: whom an agent works for, as the player reads it - a counter-intelligence file's on is the raw id when no name was
-- known (aic_ci CiNoteApproachOn: on = oname or agent.owner); the same rule as aic_ci's own facName (aic_uix FacDisplay)
local function facName(nm, fac, dflt)
    local AI = rawget(_G, "AI_Influence") or A
    if AI.FacDisplay then return AI.FacDisplay(nm, fac, dflt) end
    nm = tostring(nm or "")
    if nm ~= "" and nm ~= tostring(fac or "") then return nm end
    return dflt or "foreign"
end
local function anAgent(nm, fac)   -- "A Teladi Company agent" / "An Argon Federation agent"
    local n = facName(nm, fac, "foreign")
    return ((n:match("^[AEIOUaeiou]") and "An ") or "A ") .. n .. " agent"
end
local function byToken(officers)
    local m = {}
    for _, o in ipairs(officers or {}) do if o.token then m[o.token] = o end end
    return m
end

-- ---------------------------------------------------------------- status and medallion
-- order ids the engine uses (aiscripts/order.*.xml ids), grouped by what the pip should say
local ORD = {
    combat = { Attack = 1, AttackInRange = 1, Engage = 1, AttackObject = 1, Intercept = 1, Board = 1, Plunder = 1, Police = 1 },
    patrol = { Patrol = 1, ProtectPosition = 1, ProtectSector = 1, ProtectShip = 1, ProtectStation = 1, Escort = 1, Guard = 1 },
    trade = { TradeRoutine = 1, TradePerform = 1, SingleBuy = 1, SingleSell = 1, DistributeWares = 1, CollectWares = 1, Depot = 1 },
    mine = { MiningRoutine = 1, MiningPlayer = 1, MiningCollect = 1, CollectDropsInRadius = 1 },
    move = { MoveGeneric = 1, MoveWait = 1, MoveToObject = 1, Flee = 1, DockAndWait = 1, DockAt = 1 },
}
-- pure: o (roster entry) -> { word, text, pip }   pip is a TOK key name: good / npc / bad / accent / dim
function A.CorpsStatusOf(o)
    if type(o) ~= "table" then return { word = "unknown", text = "No word", pip = "dim" } end
    local where = tostring(o.sector or "")
    local at = (where ~= "" and where ~= "?") and (" - " .. where) or ""
    local ord = tostring(o.order or "")
    if ORD.combat[ord] then return { word = "combat", text = "In combat" .. at, pip = "bad" } end
    if o.state == "docked" then return { word = "docked", text = "Docked" .. at .. ((o.hull and o.hull < 90) and (", hull " .. math.floor(o.hull) .. "%") or ""), pip = "npc" } end
    if o.state == "transit" then return { word = "transit", text = "On the highway" .. at, pip = "accent" } end
    if ORD.patrol[ord] then return { word = "patrol", text = "Patrolling" .. at, pip = "good" } end
    if ORD.trade[ord] then return { word = "trade", text = "Trading" .. at, pip = "good" } end
    if ORD.mine[ord] then return { word = "mine", text = "Mining" .. at, pip = "good" } end
    if ORD.move[ord] then return { word = "move", text = "Under way" .. at, pip = "accent" } end
    if ord == "" and o.state == nil then return { word = "unknown", text = "No word" .. at, pip = "dim" } end
    return { word = "holding", text = "Holding" .. at, pip = "good" }
end
local RACES = { argon = 1, teladi = 1, split = 1, paranid = 1, boron = 1, terran = 1 }
-- pure: the medallion texture for an officer's post state: ring blue confirmed / amber acting / grey lost
function A.CorpsMedallion(race, ring)
    race = tostring(race or "")
    if not RACES[race] then race = "unknown" end
    ring = (ring == "acting" or ring == "lost") and ring or "conf"
    return "aic_corps_med_" .. race .. "_" .. ring
end
-- DEC-97 (Ken 2026-11-04, UI-CANVAS-8): the Officer Corps insignia. SETTINGS OTHER > INTERFACE "Rank insignia":
-- 1 BADGE (default) - the hex badge; 2 BOARD - the shoulder board; 3 STRIPES - the gold sleeve stripes the game shipped before.
-- Textures: tools/gen_corps_art.py (aic_corps_badge_/board_ large, aic_corps_ibadge_/iboard_ 48 x 32 list icons, aic_corps_rank_ stripes).
A.CORPS_INSIG = A.CORPS_INSIG or { look = 1 }
local CI = A.CORPS_INSIG
local ISTATE = { conf = true, acting = true, lost = true, sel = true }
-- A new libraries/icons.xml id registers only when the game starts (methods: a-new-libraries-icons-entry-needs-a-full-restart),
-- so after a hot /reloadui the badge and board ids are unknown: draw the stripes, which every build since #877 has, until the
-- next start. C.IsIconValid is vanilla's own check (menu_map, menu_encyclopedia). No ffi (offline gates): trust the library.
local okffi, ffi = pcall(require, "ffi")
if okffi then pcall(ffi.cdef, "bool IsIconValid(const char* iconid);") end
A._corpsIV = A._corpsIV or {}
function A.CorpsIconValid(id)
    local IV = A._corpsIV
    if IV[id] == nil then
        local ok, r = true, true
        if A._corpsIconCheck then
            ok, r = pcall(A._corpsIconCheck, id)
        elseif okffi then
            ok, r = pcall(function() return ffi.C.IsIconValid(id) end)
        end
        IV[id] = (not ok) or r == true
    end
    return IV[id]
end
-- the look as it can be drawn: SETTINGS' choice, or STRIPES while its textures are not registered yet
function A.CorpsInsigniaLook()
    local look = tonumber(CI.look) or 1
    if look == 1 and not A.CorpsIconValid("aic_corps_badge_lieutenant_conf") then return 3 end
    if look == 2 and not A.CorpsIconValid("aic_corps_board_lieutenant_conf") then return 3 end
    return look
end
-- pure: rank (+ state conf|acting|lost|sel, size "small" list icon | "large" file) -> the icon name for the chosen look, nil for no rank
function A.CorpsInsignia(rank, state, size)
    rank = tostring(rank or "")
    if not RN[rank] then return nil end
    local look = A.CorpsInsigniaLook()
    if look == 3 then return "aic_corps_rank_" .. rank end
    state = ISTATE[tostring(state or "")] and state or "conf"
    if look == 2 and state == "sel" then state = "conf" end   -- the board has no selected state; the card's frame shows it
    local fam = (look == 2) and "board" or "badge"
    return "aic_corps_" .. ((size == "large") and fam or ("i" .. fam)) .. "_" .. rank .. "_" .. state
end
-- pure: width / height of that icon as drawn (the large badge is square, the board 320 x 112, list icons and stripes 48 x 32)
function A.CorpsInsigniaAspect(size)
    local look = A.CorpsInsigniaLook()
    if size == "large" and look == 1 then return 1 end
    if size == "large" and look == 2 then return 320 / 112 end
    return 48 / 32
end

-- ---------------------------------------------------------------- vitals and the ladder
-- CLAUDE NCM-1 UI (Ken 2026-11-07 DEC-141): the roster less the small-craft pilots who serve in the non-commissioned
-- ranks - what every officer count and officer list on the boards reads. PERSONNEL OFF (m_ncmCrew) returns everyone.
function A.CorpsOfficerList(st, officers)
    local out = {}
    for _, o in ipairs(officers or {}) do
        if not (A.CorpsNcmMember and A.CorpsNcmMember(st, o)) then out[#out + 1] = o end
    end
    return out
end

-- pure: the six numbers on the ribbon
function A.CorpsVitals(st, officers, honours, mia)
    local c = A.CorpsCounts and A.CorpsCounts(st) or { authorised = 0, occupied = 0, vacant = 0, over = 0 }
    local acting = 0
    for _, occ in pairs(type(st) == "table" and st.seat or {}) do if occ.a then acting = acting + 1 end end
    local deco = 0
    for _, rec in pairs(honours or {}) do
        local any = false
        for _ in pairs(type(rec) == "table" and type(rec.awards) == "table" and rec.awards or {}) do any = true; break end
        if any then deco = deco + 1 end
    end
    local lost = 0   -- CLAUDE 584: the OFFICER CORPS tile counts officers, not the crew lost with them
    if A.CorpsFallen then
        local fl = A.CorpsFallen(st, honours, mia)
        lost = A.CorpsFallenCount and (A.CorpsFallenCount(fl)) or #fl
    end
    return { officers = #A.CorpsOfficerList(st, officers), occupied = c.occupied, authorised = c.authorised, acting = acting, vacant = c.vacant,
             decorated = deco, lost = lost }
end
-- pure: the ladder - tiers, progress to the next, what the next still needs
function A.CorpsLadder(st)
    local C = A.CORPS_SCOPE
    local cur = tonumber(type(st) == "table" and st.tier) or 0
    local score = math.floor(tonumber(type(st) == "table" and st.score) or 0)
    local tiers = {}
    for t = 0, 6 do
        tiers[#tiers + 1] = { t = t, code = "E" .. t, name = ((A.CORPS_TIER_NAME or {})[t] or ""):gsub("^E%d ", ""),
                              state = (t < cur and "done") or (t == cur and "cur") or (t == cur + 1 and "next") or "future" }
    end
    local nt = cur + 1
    local out = { tiers = tiers, cur = cur, score = score }
    if C and C.need[nt] then
        out.next = { t = nt, name = ((A.CORPS_TIER_NAME or {})[nt] or ""):gsub("^E%d ", ""), need = C.need[nt],
                     pct = math.max(0, math.min(1, score / C.need[nt])) }
        local sc = type(st) == "table" and st.scope or {}
        local n = function(v) return tonumber(v) or 0 end
        local chips = {}
        local r = C.req[nt] or {}
        if r.lxl then chips[#chips + 1] = { text = "Heavy hulls " .. (n(sc.l) + n(sc.xl)) .. " / " .. r.lxl, ok = n(sc.l) + n(sc.xl) >= r.lxl } end
        if r.xl then chips[#chips + 1] = { text = "XL hulls " .. n(sc.xl) .. " / " .. r.xl, ok = n(sc.xl) >= r.xl } end
        if r.sector then chips[#chips + 1] = { text = "Sectors held " .. n(sc.sector) .. " / " .. r.sector, ok = n(sc.sector) >= r.sector } end
        chips[#chips + 1] = { text = "Command weight " .. score .. " / " .. C.need[nt], ok = score >= C.need[nt] }
        out.next.chips = chips
        -- live #1108b466: "Command weight 362 - next tier at 350" at E4 - the weight is enough; name what the tier waits on
        if score >= C.need[nt] then
            local wait = {}
            for i = 1, #chips - 1 do if not chips[i].ok then wait[#wait + 1] = chips[i].text:lower() end end
            if #wait > 0 then out.next.waits = table.concat(wait, ", ") end
        end
    end
    return out
end

-- ---------------------------------------------------------------- KEEP ACTING (Ken 2026-10-28)
-- Live: every seat held acting above its holder's rank stood in the Orders of the Day for good (14 of 14 items), and HAIL and
-- REVIEW settle nothing - "there is actually no way to get rid of these". The player's KEEP ACTING is his decision that the
-- officer stays acting: the item leaves until something changes - he is promoted (the item turns CONFIRM), his record meets
-- the next rank (a PROMOTION item), another officer takes the seat, or the review interval the player set runs out
-- (SETTINGS m_keepActing; 0 = never). st.keep = { [billet] = { t = token, d = day } }, saved with the corps.
A.CORPS_KEEP = A.CORPS_KEEP or { DAYS = 0 }
-- pure: the player has kept this seat's holder acting, and that decision still stands
function A.CorpsKept(st, bid, day)
    local k = type(st) == "table" and type(st.keep) == "table" and st.keep[bid]
    local occ = k and st.seat and st.seat[bid]
    if not (occ and occ.a and k.t == occ.t) then return false end
    local days = tonumber(A.CORPS_KEEP.DAYS) or 0
    return days <= 0 or (tonumber(day) or 0) - (tonumber(k.d) or 0) < days
end
-- CLAUDE OVER-RANK-1 (Ken 2026-11-14, DEC-191, live 2026-11-13: "CONFIRM ALL (7)" confirmed nobody - seven officers promoted while
-- holding a lower seat acting, and the regulation (CorpsEligible) refuses anyone above a seat's rank). One rank, one kind of command
-- stays the rule: an acting officer who OUTRANKS their seat is offered for a VACANT command of their own rank - a POSTING order in
-- the Orders of the Day, and CONFIRM ALL posts them too; with no such vacancy they stay acting and are not listed as waiting on you.
-- SETTINGS > MILITARY > OFFICERS "An officer who outranks their post": THE ADMIRAL POSTS THEM* (the commander's second-in-command
-- posts them as soon as a command of their rank opens, and reports it - aic_appoint.lua CorpsOverRankTick) / YOU POST THEM.
A.CORPS_OVERRANK = A.CORPS_OVERRANK or {}
if A.CORPS_OVERRANK.mode == nil then A.CORPS_OVERRANK.mode = 1 end
-- pure: every acting officer who outranks their seat and the vacant command of their own rank each would take, one officer per
-- command -> { { seat, token, name, own, target } }. A seat the player kept acting (KEEP ACTING), a non-commissioned pilot and an
-- officer the regulation would refuse for the target are left where they are. Their own chain is preferred: a vacant command
-- above them first, then any other, each in billet order (deterministic).
function A.CorpsOverRankMoves(st, officers, registry, day)
    local out = {}
    if type(st) ~= "table" or type(st.seat) ~= "table" or not (A.CorpsLayout and A.CorpsRankOf and A.CorpsState) then return out end
    local L = A.CorpsLayout()
    local byTok = byToken(officers)
    local vac = {}
    for bid in pairs(L.byId) do if A.CorpsState(st, bid) == "vacant" then vac[#vac + 1] = bid end end
    table.sort(vac)
    local seats = {}
    for bid, occ in pairs(st.seat) do if occ.a then seats[#seats + 1] = bid end end
    table.sort(seats)
    local taken = {}
    for _, bid in ipairs(seats) do
        local occ, b = st.seat[bid], L.byId[bid]
        local o = byTok[occ.t]
        if b and o and not (A.CorpsNcmMember and A.CorpsNcmMember(st, occ.t)) and not occ.x and not A.CorpsKept(st, bid, day) then
            local own = A.CorpsRankOf(o, registry)
            if (RN[tostring(own)] or 0) > (RN[b.rank] or 99) then
                local above = {}
                local pp = b.parent
                while pp do above[pp] = true; pp = L.byId[pp] and L.byId[pp].parent end
                local pick
                for pass = 1, 2 do
                    for _, v in ipairs(vac) do
                        local vb = L.byId[v]
                        if not pick and not taken[v] and vb.rank == own and ((pass == 1) == (above[v] == true))
                           and (not A.CorpsEligibleO or A.CorpsEligibleO(st, v, o, own, false, { read = true })) then pick = v end
                    end
                end
                if pick then
                    taken[pick] = true
                    out[#out + 1] = { seat = bid, token = occ.t, name = tostring(occ.n), own = own, target = pick }
                end
            end
        end
    end
    return out
end
-- pure: record the decision -> true, or false and why
function A.CorpsKeepActing(st, bid, day)
    local occ = type(st) == "table" and st.seat and st.seat[bid]
    if not (occ and occ.a) then return false, "that seat is not held acting" end
    st.keep = st.keep or {}
    st.keep[bid] = { t = occ.t, d = tonumber(day) or 0 }
    local L = A.CorpsLayout and A.CorpsLayout()
    local scope = L and L.byId[bid] and L.byId[bid].scope or bid
    table.insert(st.log, 1, { d = tonumber(day) or 0, what = "kept acting by your decision - " .. tostring(scope), who = occ.n })
    while #st.log > 40 do table.remove(st.log) end
    return true
end
-- live: one seat, or every acting item now listed (KEEP ALL ACTING) -> how many were kept
function A.CorpsKeepActingLive(bids)
    local st = A._corps
    if type(st) ~= "table" then return 0, "the Officer Corps is not loaded yet" end
    local day = (A.GameDay and A.GameDay()) or 0
    local n = 0
    for _, bid in ipairs(type(bids) == "table" and bids or { bids }) do
        local ok = A.CorpsKeepActing(st, bid, day)
        if ok then
            n = n + 1
            local occ = st.seat[bid]
            if DebugError then DebugError("[AICHAT][CORPS] KEEP ACTING " .. tostring(occ.n) .. " in " .. tostring(bid) .. " (day " .. day .. ")") end
        end
    end
    if n > 0 and A.CorpsSave then A.CorpsSave() end
    return n
end

-- pure: how a promotion is being decided now - the CAREERS-1 review state of the endorsement for that rank -> " sentence".
-- Live #1107b390: a review with the commanding officer still read "Promotion is given in person." on the board and the file.
-- GRADE-OWED-1 (live 2026-11-16): owed = the names A.CorpsGradeOwed gives when the grade's open places are all owed to officers who
-- already hold the rank - said, so the line no longer contradicts a VACANCY of the same grade listed beside it.
function A.CorpsPromoWay(en, nx, owed)
    local rs = (type(en) == "table" and en.rank == nx) and en.reviewState or nil
    if rs == "not_yet" then
        local rv = type(en.review) == "table" and (en.review.outcomeReason or en.review.reason) or nil
        rv = rv and tostring(rv):gsub("[%.%s]+$", "") or ""
        return " The commanding officer has deferred it" .. ((rv ~= "") and (": " .. rv) or "") .. "."
    elseif rs == "vacancy" then
        local n = type(owed) == "table" and #owed or 0
        if n == 1 then return " There is no place free in that grade yet: its open place is owed to " .. owed[1] .. ", who already holds the rank." end
        if n > 1 then
            local shown = math.min(n, 3)
            local who = table.concat(owed, ", ", 1, shown - 1) .. " and " .. ((n > 3) and (tostring(n - 2) .. " others") or owed[shown])
            return " There is no place free in that grade yet: its open places are owed to " .. who .. ", who already hold the rank."
        end
        return " There is no place free in that grade yet."
    elseif rs then return " It is with the commanding officer for review." end
    return " Promotion is given in person."
end
-- pure: the officers who hold a grade without a permanent seat of it - the places aic_corps.lua CorpsPromoVacancy counts as
-- already taken (CAREERS-1: a rank grant uses a place before its holder is posted) -> sorted names (token excluded).
function A.CorpsGradeOwed(st, rank, token, officers, registry)
    local names = {}
    if type(st) ~= "table" or type(registry) ~= "table" or not A.CorpsLayout then return names end
    local byId, seen = A.CorpsLayout().byId, {}
    for _, o in ipairs(officers or {}) do
        local tok = type(o) == "table" and o.token or nil
        local e = tok and registry[tok]
        if type(e) == "table" and e.r == rank and tok ~= token and not seen[tok] and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) and (not A.RankEntryUsable or A.RankEntryUsable(e)) then   -- GEMINI CIVIL-CREW-2 (AGENT-WAYS)
            seen[tok] = true
            local bid = st.by and st.by[tok]
            local b, occ = bid and byId[bid], bid and st.seat and st.seat[bid]
            if not (b and b.rank == rank and occ and occ.t == tok and not occ.a and (not A.CorpsAuthorised or A.CorpsAuthorised(bid, st.tier))) then
                names[#names + 1] = tostring(o.name or tok)
            end
        end
    end
    table.sort(names)
    return names
end

-- ---------------------------------------------------------------- the Orders of the Day
-- pure: the decisions waiting on the player, most urgent first. ctx = { day, honours, poi, mia, registry, reviews = st.review }
-- -> { { kind, color (TOK key), icon, text, act = { { label, do = "..." , arg = ... } }, billet?, token? } }
function A.CorpsOrders(st, officers, ctx)
    ctx = ctx or {}
    local out, day = {}, tonumber(ctx.day) or 0
    if type(st) ~= "table" then return out end
    local L = A.CorpsLayout and A.CorpsLayout()
    -- MISSING: an officer adrift after his ship was lost
    for _, m in ipairs(type(ctx.mia) == "table" and ctx.mia.list or {}) do
        if m.state == "adrift" and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy("npc" .. tostring(m.seed):gsub("%-", "m"))) then   -- GEMINI CIVIL-CREW-2 (AGENT-WAYS)
            out[#out + 1] = { kind = "MISSING", color = "bad", icon = "aic_corps_ord_missing", pri = 1,
                text = tostring(m.name) .. " is adrift - lost with the " .. tostring(m.ship) .. (m.sector and (" in " .. tostring(m.sector)) or "")
                    .. (m.d and (", day " .. tostring(m.d)) or "") .. ".",
                act = { { label = "FIND", act = "map", arg = m.sector } } }
        end
    end
    -- SECURITY: an agent at large that no case officer is running
    for id, p in pairs(type(ctx.poi) == "table" and ctx.poi or {}) do
        if p.st == "at large" then
            out[#out + 1] = { kind = "SECURITY", color = "accent", icon = "aic_corps_ord_security", pri = 2, poi = id,
                -- #882 the person by name; whom he works for only once established (a file from before #882 named the employer then)
                text = (p.nm and (tostring(p.nm) .. (p.att and (" (" .. facName(p.on, p.o, "foreign") .. ")") or ""))
                        or anAgent(p.on, p.o)) .. " is at large" .. ((tonumber(p.n) or 1) > 1 and (" - " .. p.n .. " approaches") or "")
                    .. ". No case officer is on it.",
                act = { { label = "ASSIGN", act = "intel", arg = id } } }
        end
    end
    -- CONFIRM: an acting officer waiting for the player's decision
    local acting = {}
    -- Ken 2026-11-07 (CAREERS-1): the chain fill only forces officers into posts - it blocks nothing. A filled seat is listed too:
    -- once its officer holds the post's rank it is a CONFIRM like any other; until then it is not nagged (acting is the fill's point)
    for bid, occ in pairs(st.seat or {}) do if occ.a then acting[#acting + 1] = bid end end
    table.sort(acting)
    local byTokO = byToken(officers)
    local moveFor = {}   -- OVER-RANK-1: the command of their own rank each over-ranked acting officer would take
    for _, m in ipairs(A.CorpsOverRankMoves(st, officers, ctx.registry, day)) do moveFor[m.seat] = m end
    for _, bid in ipairs(acting) do
        local occ, b = st.seat[bid], L and L.byId[bid]
        -- CLAUDE (Codex paused) 620 (live 2026-11-13: "CONFIRM ALL (6)" -> "0 of 6 confirmed (serves in the non-commissioned
        -- ranks)"): a seat a non-commissioned pilot holds has no officer's decision in it - the regulation refuses every one
        if b and not (A.CorpsNcmMember and A.CorpsNcmMember(st, occ.t)) and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(occ.t)) then   -- GEMINI CIVIL-CREW-2 (AGENT-WAYS)
            local held = math.max(0, day - (tonumber(occ.d) or day))
            local rv = type(ctx.reviews) == "table" and ctx.reviews[bid] or nil
            -- CLAUDE NCM-1 UI (live #1107b400: "Cerise Rider advises waiting" after she left TG 1B for the non-commissioned
            -- ranks): a review is quoted only while its reviewer still stands above the seat - otherwise it is not current advice
            if rv and rv.by_t and A.CorpsSuperiorOf then
                local sup = A.CorpsSuperiorOf(st, bid)
                if not sup or sup.t ~= rv.by_t then rv = nil end
            end
            local advice = ""
            if rv and rv.pick and rv.pick ~= "wait" then advice = " " .. tostring(rv.by) .. " recommends " .. tostring(rv.pick) .. "."
            elseif rv and rv.pick == "wait" then advice = " " .. tostring(rv.by) .. " advises waiting." end
            -- his OWN rank decides (the regulation: confirmation needs the rank; promotion is a separate decision, made in
            -- person). Live 2026-10-26 the order passed the SEAT's rank, which always passed, and five officers were confirmed
            -- a grade above their rank.
            local o = byTokO[occ.t]
            local own = (o and A.CorpsRankOf) and A.CorpsRankOf(o, ctx.registry) or occ.r
            -- CLAUDE (Codex paused) 618 (Ken live 2026-11-13: "CONFIRM ALL (7)" confirmed nobody - log "0 of 7 confirmed, rank exceeds
            -- this Lieutenant Commander billet"): CONFIRM was offered to an officer who OUTRANKS the seat (>=), and the regulation
            -- (CorpsEligible) refuses every press. CONFIRM now needs his rank to BE the seat's; one who outranks it is told so.
            local ownN, needN = (RN[tostring(own)] or 0), (RN[b.rank] or 99)
            local meets = ownN == needN
            local over = ownN > needN and needN ~= 99
            local base = tostring(occ.n) .. " has held " .. tostring(b.scope) .. " as acting " .. title(b.rank) .. " for "
                .. held .. (held == 1 and " day." or " days.")
            -- 780 (Ken 2026-11-19, two rulings: "still enforce the command structure" + "officers still need to promote each other but
            -- it would be based on merit"): Career requirements OFF no longer lets an acting officer be confirmed into a post above
            -- their rank (the 773/774 "confirm at will" is gone). In both states CONFIRM needs their own rank to BE the seat's; with
            -- OFF they reach that rank sooner - on merit alone, promoted by their superior through the chain.
            if meets then
                out[#out + 1] = { kind = "CONFIRM", color = "npc", icon = "aic_corps_ord_confirm", pri = 3, billet = bid, token = occ.t,
                    text = base .. advice,
                    act = { { label = "CONFIRM", act = "confirm", arg = bid, rank = own }, { label = "REVIEW", act = "select", arg = bid } } }
            elseif over and moveFor[bid] then
                -- OVER-RANK-1: a command of their own rank is free - post them there (CONFIRM ALL does it too: a.over); with none
                -- free they are not listed (Ken 2026-11-14: "not listed as waiting on you")
                local m = moveFor[bid]
                local tb = L.byId[m.target]
                out[#out + 1] = { kind = "POSTING", color = "accent", icon = "aic_corps_ord_vacancy", pri = 3, billet = bid, token = occ.t,
                    text = base .. " A " .. title(own) .. " outranks this " .. title(b.rank) .. " command; " .. tostring(tb.scope) .. " has no "
                        .. title(own) .. " - post them there." .. advice,
                    act = { { label = "POST", act = "post", arg = m.target, rank = own, acting = false, over = true },
                            { label = "REVIEW", act = "select", arg = bid }, { label = "KEEP ACTING", act = "keep", arg = bid } } }
            elseif not over and not occ.x and not A.CorpsKept(st, bid, day) then   -- KEEP ACTING: the player decided he stays acting (Ken 2026-10-28); a filled seat is not nagged
                out[#out + 1] = { kind = "ACTING", color = "npc", icon = "aic_corps_ord_confirm", pri = 3, billet = bid, token = occ.t,
                    text = base .. " A " .. title(own) .. " cannot be confirmed as " .. title(b.rank) .. " - promote first, in person." .. advice,
                    act = { { label = "HAIL", act = "hail", arg = o and o.seed or nil }, { label = "REVIEW", act = "select", arg = bid },
                            { label = "KEEP ACTING", act = "keep", arg = bid } } }
            end
        end
    end
    -- VACANCY: an authorised seat nobody holds, that somebody could take
    if L and A.CorpsCandidates and officers then
        local vac = {}
        for bid in pairs(L.byId) do if A.CorpsState(st, bid) == "vacant" then vac[#vac + 1] = bid end end
        table.sort(vac, function(a, b) return (RN[L.byId[a].rank] or 0) > (RN[L.byId[b].rank] or 0) or (RN[L.byId[a].rank] == RN[L.byId[b].rank] and a < b) end)
        local shown = 0
        for _, bid in ipairs(vac) do
            local n = #A.CorpsCandidatesShown(st, bid, officers, ctx.registry)   -- CLAUDE CORPS-RP-1
            if n > 0 and shown < 2 then
                shown = shown + 1
                local b = L.byId[bid]
                out[#out + 1] = { kind = "VACANCY", color = "accent", icon = "aic_corps_ord_vacancy", pri = 4, billet = bid,
                    text = tostring(b.scope) .. " has no " .. title(b.rank) .. ". " .. n .. " officer" .. (n == 1 and " is" or "s are") .. " eligible.",
                    act = { { label = "APPOINT", act = "select", arg = bid } } }
            end
        end
    end
    -- #878 POSTING: a superior's proposal for an empty seat in his command (the player confirms; nothing is posted without him)
    local career = type(ctx.career) == "table" and ctx.career or {}
    local byTokC = byToken(officers)
    local props = {}
    for bid in pairs(career.propose or {}) do props[#props + 1] = bid end
    table.sort(props)
    for _, bid in ipairs(props) do
        local pr = career.propose[bid]
        local o = byTokC[pr.tok]
        -- #878d only once his letter arrived (dl), only while the officer is unposted and still of the rank proposed
        local rkNow = (o and A.CorpsRankOf) and A.CorpsRankOf(o, ctx.registry) or pr.rank
        if L and L.byId[bid] and o and pr.dl ~= false and not (st.by and st.by[pr.tok]) and rkNow == pr.rank
           and A.CorpsState(st, bid) == "vacant" and A.CorpsEligibleO(st, bid, o, pr.rank, true, { read = true }) then   -- #886/#887 S1 never a barred officer
            out[#out + 1] = { kind = "POSTING", color = "accent", icon = "aic_corps_ord_vacancy", pri = 4, billet = bid, token = pr.tok,
                text = tostring(pr.by) .. " proposes " .. tostring(pr.n) .. " for " .. tostring(pr.scope) .. (pr.acting and " (acting)" or "") .. ". " .. tostring(pr.reason),
                act = { { label = "CONFIRM", act = "post", arg = bid, rank = pr.rank, acting = pr.acting }, { label = "DISMISS", act = "dismiss", arg = bid, what = "POSTING" } } }
        end
    end
    -- #878 CAREER: a task a superior would give an officer's ship toward his next rank (advice: the player orders it or not)
    local adv = {}
    for tok in pairs(career.advise or {}) do adv[#adv + 1] = tok end
    table.sort(adv)
    for _, tok in ipairs(adv) do
        local a = career.advise[tok]
        if byTokC[tok] and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(byTokC[tok])) then   -- GEMINI CIVIL-CREW-2 (AGENT-WAYS)
            out[#out + 1] = { kind = "CAREER", color = "accent", icon = "aic_corps_ord_security", pri = 6, token = tok,
                text = tostring(a.by) .. " would send " .. tostring(a.n) .. " on " .. (A.CareerTaskWords and A.CareerTaskWords(a.verb, a.dest or a.sector) or ("a reconnaissance sweep of " .. tostring(a.sector or "their sector"))) .. ". " .. tostring(a.reason),
                act = { { label = "ORDER", act = "order", arg = tok }, { label = "DISMISS", act = "dismiss", arg = tok, what = "CAREER" } } }
        end
    end
    -- PROMOTION: an officer whose service record already meets the next rank's regulations (promotion is said in person)
    if A.HonoursCheck and A.PROMO_GATE ~= false and type(ctx.honours) == "table" and A.CorpsRankOf then   -- regulations off: no standing orders
        local cand = {}
        for _, o in ipairs(officers or {}) do
            local rk = A.CorpsRankOf(o, ctx.registry)
            local nx = NEXT[rk]
            local rec = ctx.honours[o.token]
            -- #886/#887 S1 review (law-ui 4): an officer barred from promotion is no candidate for it
            local barredP = A.PersonnelBarred and A.PersonnelBarred(o.token, "promote", { read = true })
            -- CLAUDE (Codex paused) 618 (Ken live 2026-11-13: a Lance Corporal was offered Lieutenant Commander): a pilot who serves in the
            -- non-commissioned ranks rises on that ladder, never by an officer's promotion (NCM-1; aic_corps.lua CorpsNcmMember)
            local ncm = A.CorpsNcmMember and A.CorpsNcmMember(st, o)
            if nx and rec and not barredP and not ncm and A.HonoursCheck(rec, nx, day) then
                if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(o)) then cand[#cand + 1] = { o = o, rk = rk, nx = nx } end   -- GEMINI CIVIL-CREW-2 (AGENT-WAYS)
            end
        end
        -- live #1107b394: a promotion with the commanding officer is not a decision waiting on the player (the file says who
        -- decides); a deferred one, or one with no place free, stays - the player may still act on it
        for i = #cand, 1, -1 do
            local enC = type(ctx.career) == "table" and ctx.career.endorse and ctx.career.endorse[cand[i].o.token] or nil
            if type(enC) == "table" and enC.rank == cand[i].nx and enC.reviewState ~= nil and enC.reviewState ~= "not_yet" and enC.reviewState ~= "vacancy" then
                table.remove(cand, i)
            end
        end
        table.sort(cand, function(a, b) return (RN[a.rk] or 0) > (RN[b.rk] or 0) or (RN[a.rk] == RN[b.rk] and tostring(a.o.name) < tostring(b.o.name)) end)
        for i = 1, math.min(2, #cand) do
            local c = cand[i]
            local en = type(ctx.career) == "table" and ctx.career.endorse and ctx.career.endorse[c.o.token] or nil
            -- GRADE-OWED-1: no place because the open ones are owed (open > 0 yet refused) -> name who they are owed to
            local owed
            if type(en) == "table" and en.rank == c.nx and en.reviewState == "vacancy" and A.CorpsPromoVacancy and A.CorpsOpenBillets then
                local offAll = A._corpsOfficersAll or officers
                local okV = A.CorpsPromoVacancy(st, c.nx, c.o.token, offAll, ctx.registry, true)
                if not okV and (A.CorpsOpenBillets(st, c.nx)) > 0 then owed = A.CorpsGradeOwed(st, c.nx, c.o.token, offAll, ctx.registry) end
            end
            out[#out + 1] = { kind = "PROMOTION", color = "gold", icon = "aic_corps_ord_promotion", pri = 5, token = c.o.token,
                text = tostring(c.o.name) .. "'s record meets the regulations for " .. title(c.nx) .. "."
                    .. ((en and en.rank == c.nx) and (" " .. tostring(en.by) .. " recommends the promotion.") or "") .. A.CorpsPromoWay(en, c.nx, owed),
                act = { { label = "HAIL", act = "hail", arg = c.o.seed } } }
        end
    end
    -- #886/#887 S1 the Admiral's orders still open (aic_personnel.lua): SHIP NOT TAKEN, RESTORED, SHIPS UNDER A LIEUTENANT
    if A.PersonnelOrdersLines then
        local okP, lines = pcall(A.PersonnelOrdersLines, st, officers, ctx)
        if okP and type(lines) == "table" then for _, l in ipairs(lines) do out[#out + 1] = l end end
    end
    if A.InKindOrders then
        for _,line in ipairs(A.InKindOrders())do out[#out+1]=line end
    end
    if A.UpkeepBoardLine then
        local req=A.UpkeepBoardLine();if req then out[#out+1]=req end
    end
    table.sort(out, function(a, b) if a.pri ~= b.pri then return a.pri < b.pri end return tostring(a.text) < tostring(b.text) end)
    return out
end

-- ---------------------------------------------------------------- the corps log
-- pure: postings, reliefs, decorations and losses, newest first -> { { d, kind (TOK key), text } }
-- pure: one posting-log entry as the console says it -> kind (TOK key), text
function A.CorpsLogLine(e)
    local who, what = tostring(e and e.who or "An officer"), tostring(e and e.what or "")
    local scope, why = what:match("^relieved %- (.-) %((.*)%)$")
    if not scope then scope = what:match("^relieved %- (.+)$") end
    if scope then
        if why == "lost in action" then return "dim", who .. " lost in action - " .. scope .. "." end
        if why == "relieved by the player" then return "bad", who .. " relieved of " .. scope .. " by your order." end
        -- #886/#887 S1 a relief by the Admiral's order (the RELIEVE button, or an order from his file) - its cause after the colon
        local cause = why and (why:match("^by order of the Commander%-in%-Chief:?%s*(.*)$")
            or why:match("^by order of the Admiral of the Fleet:?%s*(.*)$"))   -- historical records retain their original title
        if cause then return "bad", who .. " relieved of " .. scope .. " by your order" .. ((cause ~= "") and (" - " .. cause) or "") .. "." end
        local up = why and why:match("^promoted to (.+)$")
        if up then return "good", who .. " left " .. scope .. " on promotion to " .. up .. "." end
        local by = why and why:match("^passed over %- (.+) appointed$")
        if by then return "bad", who .. " passed over for " .. scope .. "; " .. by .. " appointed." end
        return "bad", who .. " relieved of " .. scope .. (why and (" (" .. why .. ")") or "") .. "."
    end
    local career = what:match("^CAREER (.+)$")
    if career then return "accent", who .. " " .. career end
    local csc = what:match("^CONFIRMED %- (.+)$")
    if csc then return "good", who .. " confirmed in command of " .. csc .. "." end
    local asc = what:match("^ACTING again %- (.+)$")
    if asc then return "npc", who .. " is acting again in " .. asc .. ": the confirmation needs a promotion first." end
    local rk, sc, tag = what:match("^ACTING (.-) %- (.-) %((.*)%)$")
    if rk and tag == "succession" then return "npc", who .. " took acting command of " .. sc .. "." end
    rk, sc = what:match("^ACTING (.-) %- (.+)$")
    if rk then return "npc", who .. " posted as acting " .. rk .. ", " .. sc .. "." end
    rk, sc = what:match("^(.-) %- (.+)$")
    if rk and sc and e and e.who then return "good", who .. " posted as " .. rk .. ", " .. sc .. "." end
    return (what:find("establishment", 1, true) and "accent") or "label", (e and e.who and (who .. ": ") or "") .. what
end
-- pure: the fallen - dead with their ship, or never found after it (an adrift officer is missing, not fallen)
-- -> { { token?, name?, ship, sector, d } }
function A.CorpsFallen(st, honours, mia)
    local out, seen = {}, {}
    for _, m in ipairs(type(mia) == "table" and mia.list or {}) do
        if m.state == "fallen" then
            local tok = (m.seed and m.seed ~= "") and ("npc" .. tostring(m.seed):gsub("%-", "m")) or nil
            local k = tok or ("name:" .. tostring(m.name))
            if not seen[k] then
                seen[k] = true
                -- CLAUDE 584: crew found adrift by a search (the old register text "a lost ship" was only ever written for them)
                out[#out + 1] = { token = tok, name = m.name, ship = m.ship, sector = m.sector, d = tonumber(m.d) or 0,
                                  crew = (m.crew == true or tostring(m.ship) == "a lost ship") or nil }
            end
        end
    end
    -- killed with the ship: the record says so (lost without eva); the name is the posting log's "lost in action" line
    local names = {}
    for _, e in ipairs(type(st) == "table" and st.log or {}) do
        if tostring(e.what or ""):find("(lost in action)", 1, true) and e.who then names[#names + 1] = { n = e.who, d = tonumber(e.d) or 0 } end
    end
    for tok, rec in pairs(honours or {}) do
        local l = type(rec) == "table" and rec.lost or nil
        if type(l) == "table" and not l.eva and not seen[tok] then
            seen[tok] = true
            local nm
            for _, x in ipairs(names) do if x.d == tonumber(l.d) then nm = x.n end end
            out[#out + 1] = { token = tok, name = nm, ship = l.ship, sector = l.sector, d = tonumber(l.d) or 0 }
        end
    end
    table.sort(out, function(a, b) return a.d > b.d end)
    return out
end
-- pure (584, live 583: "Lost with the a lost ship ... Served from day 165" under LIEUTENANT, for crew): the memorial's line for
-- one of the fallen. from = the day his service began (nil = not on record)
function A.CorpsFallenLine(f, from)
    f = type(f) == "table" and f or {}
    local ship = tostring(f.ship or "")
    local with = (ship == "" or ship == "ship" or ship == "a lost ship" or ship == "a ship of ours") and "a ship of ours" or ("the " .. ship)
    from = tonumber(from)
    -- 586 (live 585: "Served from day 0." under every officer): the days served, which is what a reader wants
    local served = (from and not f.crew) and math.floor((tonumber(f.d) or 0) - from) or 0
    return "Lost with " .. with .. ((f.sector and f.sector ~= "") and (" in " .. tostring(f.sector)) or "") .. ", day " .. tostring(f.d) .. "."
        .. ((served >= 1) and ("  Served " .. served .. " day" .. ((served == 1) and "" or "s") .. ".") or "")
end
-- pure (584): officers and crew among the fallen -> officers, crew
function A.CorpsFallenCount(fallen)
    local o, c = 0, 0
    for _, f in ipairs(type(fallen) == "table" and fallen or {}) do
        if type(f) == "table" and f.crew then c = c + 1 else o = o + 1 end
    end
    return o, c
end
-- pure (TIME-WORDS, DEC-111, Ken 2026-11-05): a log line says how long ago in game time ("this hour", "36 h ago", "3 days ago"),
-- as FLEET does; careers (tenure, requirements) keep service days. d and now are the posting log's hour clock (A.GameDay).
-- A.TimeAgo (aic_fleet_board.lua) is read at call time; without it the hours are given plainly. No stamp -> "earlier", never a
-- made-up time.
function A.CorpsLogWhen(d, now)
    d, now = tonumber(d), tonumber(now)
    if not d or d <= 0 or not now then return "earlier" end
    local h = math.max(0, now - d)
    if A.TimeAgo then return A.TimeAgo(h) end
    return math.floor(h) .. " h ago"
end
function A.CorpsLogFeed(st, honours, mia, officers, max)
    local out = {}
    -- CLAUDE (Codex paused) 585 (live 584: "lost in action" of an officer adrift in a suit; "lost with the a lost ship" once per
    -- crew): the posting log only knows the seat emptied when the ship died; the register of people adrift knows what became of
    -- him. One line per officer says both, and crew lost with one ship are one line. Display only - nothing stored changes.
    local list = type(mia) == "table" and type(mia.list) == "table" and mia.list or {}
    local function withShip(m)
        local ship = tostring(m.ship or "")
        return (ship == "" or ship == "ship" or ship == "a lost ship" or ship == "a ship of ours") and "a ship of ours" or ("the " .. ship)
    end
    local function isCrew(m) return m.crew == true or tostring(m.ship) == "a lost ship" end
    local told = {}
    local function fate(who, d)   -- the register's record of this officer's loss (same clock as the posting log: A.GameDay)
        for _, m in ipairs(list) do
            local nm = tostring(m.name or "")
            if nm ~= "" and not isCrew(m) and (who == nm or who:sub(-(#nm + 1)) == " " .. nm)
                and math.abs((tonumber(m.d) or 0) - (tonumber(d) or 0)) <= 1 then return m end
        end
    end
    for _, e in ipairs(type(st) == "table" and st.log or {}) do
        local kind, text = A.CorpsLogLine(e)
        local scope = tostring(e.what or ""):match("^relieved %- (.-) %(lost in action%)$")
        local m = scope and e.who and fate(tostring(e.who), e.d) or nil
        if m then
            local who = tostring(e.who)
            if m.state == "adrift" then kind, text, told[m] = "bad", who .. " adrift after " .. withShip(m) .. " was lost - " .. scope .. ".", true
            elseif m.state == "recovered" then kind, text = "dim", who .. " left " .. scope .. " when " .. withShip(m) .. " was lost."
            elseif m.state == "fallen" then kind, text, told[m] = "dim", who .. " lost in action with " .. withShip(m) .. " - " .. scope .. ".", true end
        end
        out[#out + 1] = { d = tonumber(e.d) or 0, kind = kind, text = text }
    end
    local names = {}
    for _, o in ipairs(officers or {}) do names[o.token] = o.name end
    -- CLAUDE (Codex paused) 592 (live 585-591: one officer's decorations in one hour took five of the log's eight lines and a
    -- loss fell off it): one line per officer per hour - "X decorated: A, B, C" in a fixed order, three named, then "and N more"
    local deco, dorder = {}, {}
    for tok, rec in pairs(honours or {}) do
        for code, a in pairs(type(rec) == "table" and type(rec.awards) == "table" and rec.awards or {}) do
            local h = A.HONOURS_BY and A.HONOURS_BY[code]
            local cite = type(a) == "table" and type(a.cites) == "table" and a.cites[1] or nil   -- newest citation first
            if h and names[tok] then
                local d = tonumber(cite and cite.d) or 0
                local k = tostring(tok) .. "|" .. tostring(d)
                if not deco[k] then deco[k] = { d = d, name = tostring(names[tok]), list = {} }; dorder[#dorder + 1] = k end
                deco[k].list[#deco[k].list + 1] = tostring(h.short or h.name)
            end
        end
    end
    table.sort(dorder)
    for _, k in ipairs(dorder) do
        local g = deco[k]
        table.sort(g.list)
        local shown = {}
        for i = 1, math.min(3, #g.list) do shown[i] = g.list[i] end
        out[#out + 1] = { d = g.d, kind = "gold", text = g.name .. " decorated: " .. table.concat(shown, ", ")
            .. ((#g.list > 3) and (" and " .. (#g.list - 3) .. " more") or "") }
    end
    local crew, order = {}, {}
    for _, m in ipairs(list) do
        if m.state == "fallen" and isCrew(m) then
            local k = withShip(m) .. "|" .. tostring(tonumber(m.d) or 0)
            if not crew[k] then crew[k] = { n = 0, m = m }; order[#order + 1] = k end
            crew[k].n = crew[k].n + 1
        elseif m.state == "fallen" then
            if not told[m] then out[#out + 1] = { d = tonumber(m.d) or 0, kind = "dim", text = tostring(m.name) .. " lost with " .. withShip(m) .. "." } end
        elseif m.state == "recovered" then
            out[#out + 1] = { d = tonumber(m.dt or m.d) or 0, kind = "good", text = tostring(m.name) .. " recovered after " .. withShip(m) .. " was lost." }
        elseif m.state == "adrift" and not told[m] then
            out[#out + 1] = { d = tonumber(m.d) or 0, kind = "bad", text = tostring(m.name) .. " adrift"
                .. ((m.sector and m.sector ~= "") and (" in " .. tostring(m.sector)) or "") .. " after " .. withShip(m) .. " was lost." }
        end
    end
    for _, k in ipairs(order) do
        local c = crew[k]
        out[#out + 1] = { d = tonumber(c.m.d) or 0, kind = "dim", text = (c.n == 1) and (tostring(c.m.name) .. ", crew, lost with " .. withShip(c.m) .. ".")
            or (c.n .. " crew lost with " .. withShip(c.m) .. ".") }
    end
    table.sort(out, function(a, b) return a.d > b.d end)
    while #out > (max or 8) do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------- the chart on leaf columns
-- pure: the focus billet and two levels under it, laid out so a parent spans exactly its children's columns.
-- -> { cols = N, levels = { { { id, col, span, first, last, only, parentCol } } } } ; childless boxes take one column
function A.CorpsTree(st, focus, maxLeaves)
    maxLeaves = maxLeaves or 8
    local L = A.CorpsLayout()
    local vis = A.CorpsVisibleChildren
    local function kids(id)
        if A.CorpsState(st, id) == "locked" then return {} end
        return vis(st, id)
    end
    local l2 = kids(focus)
    local l3 = {}
    for _, c in ipairs(l2) do
        local g = kids(c)
        l3[c] = g
    end
    -- width of each level-2 box = its children (at least 1); trim the widest until the total fits
    local function width(c) return math.max(1, #(l3[c] or {})) end
    local total = 0
    for _, c in ipairs(l2) do total = total + width(c) end
    while total > maxLeaves do
        local wi, wv = nil, 0
        for _, c in ipairs(l2) do if #(l3[c] or {}) > wv then wi, wv = c, #l3[c] end end
        if not wi or wv <= 1 then break end
        table.remove(l3[wi])
        total = total - 1
    end
    local cols = math.max(1, total)
    local lv1 = { { id = focus, col = 1, span = cols } }
    local lv2, lv3 = {}, {}
    local col = 1
    for i, c in ipairs(l2) do
        local w = width(c)
        lv2[#lv2 + 1] = { id = c, col = col, span = w, first = (i == 1), last = (i == #l2), only = (#l2 == 1) }
        local g = l3[c] or {}
        for j, gid in ipairs(g) do
            lv3[#lv3 + 1] = { id = gid, col = col + j - 1, span = 1, first = (j == 1), last = (j == #g), only = (#g == 1), parent = c }
        end
        if #g == 0 then lv3[#lv3 + 1] = { id = nil, col = col, span = 1, gap = true } end
        col = col + w
    end
    return { cols = cols, levels = { lv1, lv2, lv3 } }
end

-- ---------------------------------------------------------------- bonds
-- pure: who stands with whom, from records only -> { { a = token, b = token, an, bn, kind = mentor|shipmates|rivalry, label, since } }
--  mentor     the mentor ledger (aic_mentor: by[protegeSeed] = { m, mn, p, pn, formed, state })
--  shipmates  two officers holding seats under the same parent billet for 7+ days
--  rivalry    the posting log: one officer relieved of a billet that another then took (he took my command)
-- RELATIONSHIPS-1 (DEC-106, Ken 2026-11-05 "ties from the record"), two more, read-only from existing records:
--  comrades   two of your officers were both aces of the same named battle (aic_battles b.aces, fac = player): "fought beside"
--  rivalry    (at odds) a board of inquiry's reprimand / concern / relief that its subject disputed (aic_board list: tok vs board)
-- battles = AI_Influence._battles.list (oldest first), boards = AI_Influence._boards.list; both optional (nil = not read).
-- Kinds never overwrite each other: a pair may be shipmates AND comrades. CorpsEulogist skips only rivalry, so a comrade may
-- speak at a memorial and a disputant never does.
function A.CorpsBonds(st, officers, mentor, day, battles, boards)
    day = tonumber(day) or 0
    local out, seen = {}, {}
    local function key(a, b, k) return (a < b and (a .. b) or (b .. a)) .. k end
    local function add(a, b, an, bn, kind, label, since, where)   -- where (283): the command, the scope or the battle, from the record
        if not a or not b or a == b then return end
        local k = key(a, b, kind)
        if seen[k] then return end
        seen[k] = true
        out[#out + 1] = { a = a, b = b, an = an, bn = bn, kind = kind, label = label, since = since, where = where }
    end
    local function tokOfSeed(seed) return seed and ("npc" .. tostring(seed):gsub("%-", "m")) or nil end
    -- 285 (Codex review FIX): the posting log and the board name officers by NAME only. A name resolves to a token only when
    -- exactly one current officer bears it; two officers named alike make the tie unknown, and it is left out - never guessed
    -- from the roster's order (the prompt states a tie as a fact of that officer's record).
    local function uniqueTok(name)
        if name == nil then return nil end
        local found
        for _, o in ipairs(officers or {}) do
            if o.name == name then
                if found then return nil end
                found = o.token
            end
        end
        return found
    end
    for _, r in pairs(type(mentor) == "table" and mentor.by or {}) do
        add(tokOfSeed(r.m), tokOfSeed(r.p), r.mn, r.pn, "mentor", (r.state == "active") and "mentor" or "former mentor", r.formed)
    end
    if type(st) == "table" and A.CorpsLayout then
        local L = A.CorpsLayout()
        local under = {}
        for bid, occ in pairs(st.seat or {}) do
            local b = L.byId[bid]
            if b and b.parent and (day - (tonumber(occ.d) or day)) >= 7 then
                under[b.parent] = under[b.parent] or {}
                table.insert(under[b.parent], occ)
            end
        end
        for pid, group in pairs(under) do
            table.sort(group, function(x, y) return tostring(x.t) < tostring(y.t) end)
            for i = 1, #group do for j = i + 1, #group do
                local x, y = group[i], group[j]
                add(x.t, y.t, x.n, y.n, "shipmates", "served together", math.max(tonumber(x.d) or 0, tonumber(y.d) or 0), L.byId[pid] and L.byId[pid].scope)
            end end
        end
        -- rivalry: "X: relieved - Scope ..." followed (newer, lower index) by "Y: ... - Scope" for the same scope
        local logl = st.log or {}
        for i = #logl, 1, -1 do
            local e = logl[i]
            local w = tostring(e.what or "")
            local scope = w:match("^relieved %- (.-) %(") or w:match("^relieved %- (.+)$")
            if scope and e.who and not w:find("(lost in action)", 1, true) then
                for j = i - 1, 1, -1 do
                    local f = logl[j]
                    if f.who and f.who ~= e.who and tostring(f.what or ""):find(" - " .. scope, 1, true) then
                        local ta, tb = uniqueTok(e.who), uniqueTok(f.who)   -- 285: an ambiguous name ties nobody
                        add(ta, tb, e.who, f.who, "rivalry", "took " .. tostring(e.who) .. "'s command", f.d, scope)
                        break
                    end
                end
            end
        end
    end
    -- RELATIONSHIPS-1 comrades: newest battle first, so a pair shows the latest battle they fought side by side
    local blist = type(battles) == "table" and battles or {}
    for i = #blist, 1, -1 do
        local b = blist[i]
        if type(b) == "table" then
            local ours = {}
            for _, a in ipairs(type(b.aces) == "table" and b.aces or {}) do
                if type(a) == "table" and a.fac == "player" and tostring(a.seed or "") ~= "" then ours[#ours + 1] = a end
            end
            local bn = (type(b.names) == "table" and b.names.player) or ("the battle of " .. tostring(b.sec or "an unnamed sector"))
            for x = 1, #ours do for y = x + 1, #ours do
                add(tokOfSeed(ours[x].seed), tokOfSeed(ours[y].seed), ours[x].cap, ours[y].cap, "comrades", "fought beside at " .. tostring(bn), tonumber(b.hour), tostring(bn))
            end end
        end
    end
    -- RELATIONSHIPS-1 at odds: a disputed adverse finding sets the subject against the officer who sat the board
    local ODDS = { reprimand = true, ["concern noted"] = true, ["relief recommended"] = true }
    for _, r in ipairs(type(boards) == "table" and boards or {}) do
        if type(r) == "table" and r.resp == "dispute" and ODDS[tostring(r.finding)] and tostring(r.tok or "") ~= "" then
            local bt = uniqueTok(r.board)   -- 285: an ambiguous board officer ties nobody
            add(r.tok, bt, r.who, r.board, "rivalry", "disputed the board's " .. tostring(r.finding), nil)
        end
    end
    return out
end

-- ---------------------------------------------------------------- ties in conversation
-- RELATIONSHIPS-1 the prompt consumer (DEC-106, Ken 2026-11-05 "ties from the record"): your own officer, talking to you, knows
-- who they served with, fought beside and clashed with - from these same bonds, never invented. Mentor and proteges already ride
-- MentorPromptBlock (#701), so they are not repeated here. SETTINGS SOCIAL "Officer ties" ON* / OFF (A.CORPS_TIES.on).
A.CORPS_TIES = A.CORPS_TIES or { on = true }
if A.CORPS_TIES.on == nil then A.CORPS_TIES.on = true end
local TIE_ORDER = { rivalry = 1, comrades = 2, shipmates = 3 }
-- pure: what one officer (token tok) can say of each tie, from their own side of it; rivalries first, at most max (default 5).
-- day (optional, the corps day) says how long two officers have served side by side. Live 282: a vague "served together under
-- one command" let the model invent "frontier patrols before I joined the Argon fleet" - each line now names the record's own facts.
function A.CorpsTiesLines(bonds, tok, max, day)
    local picked = {}
    for i, b in ipairs(type(bonds) == "table" and bonds or {}) do
        if type(b) == "table" and TIE_ORDER[b.kind] and tok and (b.a == tok or b.b == tok) then picked[#picked + 1] = { b = b, i = i } end
    end
    table.sort(picked, function(x, y)
        local kx, ky = TIE_ORDER[x.b.kind], TIE_ORDER[y.b.kind]
        if kx ~= ky then return kx < ky end
        return x.i < y.i
    end)
    local out = {}
    for _, p in ipairs(picked) do
        if #out >= (tonumber(max) or 5) then break end
        local b = p.b
        local mine = (b.a == tok)
        local other = tostring((mine and b.bn or b.an) or "another officer")
        local lab = tostring(b.label or "")
        local line
        local where = (b.where and tostring(b.where) ~= "") and tostring(b.where) or nil
        if b.kind == "shipmates" then
            local held = (tonumber(day) and tonumber(b.since)) and math.max(0, tonumber(day) - tonumber(b.since)) or nil
            line = other .. ": a fellow officer under " .. (where or "the same command")
                .. (held and (" these " .. held .. (held == 1 and " day" or " days")) or "") .. ", each in your own post"
        elseif b.kind == "comrades" then
            line = other .. ": you fought beside each other" .. (lab:match("^fought beside( at .+)$") or "")
        elseif lab:find("^disputed") then
            local what = lab:match("^disputed the board's (.+)$") or "finding"
            line = mine and (other .. ": sat the board whose " .. what .. " you disputed") or (other .. ": disputed the " .. what .. " your board gave")
        else   -- the posting log: a = relieved of the command, b = took it
            local of = where and (" of " .. where) or ""
            line = mine and (other .. ": took your command" .. of) or (other .. ": you took their command" .. of)
        end
        out[#out + 1] = line
    end
    return out
end
-- the turn's text: nil when OFF, when the speaker is not your officer, before the corps and roster are read (never a read inside
-- a prompt build), or when they have no tie on record
function A.CorpsTiesPromptFor(T)
    if A.CORPS_TIES.on == false then return nil end
    local ctx = type(T) == "table" and T.ctx or nil
    if type(ctx) ~= "table" or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil end
    local seed = tostring(ctx.npc_seed or "")
    local st, officers = A._corps, A._corpsOfficers
    if seed == "" or type(st) ~= "table" or type(officers) ~= "table" or not A.CorpsBonds then return nil end
    local tok = "npc" .. (seed:gsub("%-", "m"))
    local bonds = A.CorpsBonds(st, officers, A._mentor, (A.GameDay and A.GameDay()) or 0, A._battles and A._battles.list, A._boards and A._boards.list)   -- the board's own day
    local day = (A.GameDay and A.GameDay()) or 0
    local lines = A.CorpsTiesLines(bonds, tok, 5, day)
    if #lines == 0 then return nil end
    return " OFFICERS YOU KNOW FROM THE SERVICE RECORD (besides your own chain of command): " .. table.concat(lines, "; ") .. "."
        .. " That is all the record holds about them - never invent where, when or how you met beyond it. How you feel about each of"
        .. " them is your own, in character."
end

-- ---------------------------------------------------------------- the force under a seat
-- pure: the ships a seat commands through the chain (authority is the corps, not the vanilla formation) - each seated
-- officer below it (and its own holder) brings his ship and his own formation -> { s, m, l, xl, total }
local CLS = { S = "s", M = "m", L = "l", XL = "xl" }
function A.CorpsCommandForce(st, bid, officers)
    local out = { s = 0, m = 0, l = 0, xl = 0, total = 0 }
    if type(st) ~= "table" or not A.CorpsLayout then return out end
    local L = A.CorpsLayout()
    local byTok = byToken(officers)
    local function walk(id)
        local occ = st.seat and st.seat[id]
        local o = occ and byTok[occ.t]
        if o then
            local k = CLS[tostring(o.cls)]
            if k then out[k] = out[k] + 1; out.total = out.total + 1 end
            if type(o.force) == "table" then
                for _, kk in ipairs({ "s", "m", "l", "xl" }) do out[kk] = out[kk] + (tonumber(o.force[kk]) or 0) end
                out.total = out.total + (tonumber(o.force.total) or 0)
            end
        end
        for _, c in ipairs((L.byId[id] and L.byId[id].children) or {}) do walk(c) end
    end
    walk(bid)
    return out
end

-- pure: the REPAIR PLAN for seats confirmed a grade above their holder's granted rank (the #877 board's CONFIRM passed the
-- seat's rank, 2026-10-26). #886/#887 S1 (Personnel Core v2 4.9, EC7): nothing is changed here - the board calls it inside a
-- draw. One grade above -> ACTING again (CorpsRepairApply, on the next poll); MORE than one grade above, or a holder barred from
-- posting -> RELIEVED (PersonnelRelieveLater, on the next poll), never re-seated as acting.
-- -> fixed (names), relieve { { bid, t, n, why } }, plan { { bid, own } }
function A.CorpsRepairConfirmed(st, officers, registry, day)
    local fixed, relieve, plan = {}, {}, {}
    if type(st) ~= "table" or type(registry) ~= "table" or not A.CorpsLayout then return fixed, relieve, plan end
    local L = A.CorpsLayout()
    local byTok = byToken(officers)
    local bids = {}
    for bid in pairs(st.seat or {}) do bids[#bids + 1] = bid end
    table.sort(bids)
    for _, bid in ipairs(bids) do
        local occ = st.seat[bid]
        local b = L.byId[bid]
        local o = byTok[occ.t]
        -- his own rank: the one the player granted, else the one his command gives him (CorpsRankOf - what the regulation reads).
        -- A rank by command can fall later (ships lost), so that case is repaired ONLY where the posting log shows the bad
        -- confirmation itself ("CONFIRMED - <scope>" by him); a granted rank is repaired on sight (live: Mumi Lu, a Lieutenant
        -- by command, stayed confirmed as Commander - the first repair read granted ranks only)
        local e = registry[occ.t]
        local granted = e and RN[tostring(e.r)] and tostring(e.r) or nil
        local own = granted or ((o and A.CorpsRankOf) and A.CorpsRankOf(o, registry)) or nil
        local evidence = granted ~= nil
        -- #878d a confirmation that stamped the rank it was given under (occ.cr) was lawful when made: a rank by command that
        -- falls later (a ship lost) does not undo it (review finding). Only the old, unstamped confirmations are read from the log.
        if not evidence and occ.cr == nil then
            for _, ent in ipairs(st.log or {}) do
                if ent.who == occ.n and ent.what == ("CONFIRMED - " .. tostring(b and b.scope)) then evidence = true; break end
            end
        end
        local gap = (b and own and RN[own]) and ((RN[b.rank] or 0) - RN[own]) or 0
        local barred = A.PersonnelBarred and A.PersonnelBarred(tostring(occ.t), "post", { read = true }) or false
        -- ExerciseFill waives rank alone; normal board repair keeps that waiver, never a posting bar.
        if b and barred then
            relieve[#relieve + 1] = { bid = bid, t = occ.t, n = occ.n, why = "barred from posting" }
        elseif b and occ.x ~= "exercise" and gap > 1 and ((occ.a and granted) or (not occ.a and o and evidence)) then
            relieve[#relieve + 1] = { bid = bid, t = occ.t, n = occ.n, why = "a rank " .. gap .. " grades below the post" }
        elseif b and occ.x ~= "exercise" and not occ.a and gap == 1 and o and evidence then
            plan[#plan + 1] = { bid = bid, own = own }
            fixed[#fixed + 1] = tostring(occ.n)
        end
    end
    return fixed, relieve, plan
end
-- the plan's ACTING-again half, applied OUTSIDE a draw (aic_personnel's poll) -> names put back to acting
function A.CorpsRepairApply(st, plan, day)
    local out = {}
    if type(st) ~= "table" or not A.CorpsLayout then return out end
    local L = A.CorpsLayout()
    for _, p in ipairs(plan or {}) do
        local occ, b = st.seat and st.seat[p.bid], L.byId[p.bid]
        if occ and b and not occ.a then
            occ.a, occ.r = true, p.own
            table.insert(st.log, 1, { d = day, what = "ACTING again - " .. b.scope, who = occ.n })
            out[#out + 1] = tostring(occ.n)
        end
    end
    while #(st.log or {}) > 40 do table.remove(st.log) end
    return out
end

-- ---------------------------------------------------------------- the officer file
-- pure: the facts of one officer's file (the card's traits come separately, async) -> table
-- pure: a service day as words (DEC-111: careers count service days; a screen never prints a raw "day N" - live 450 showed
-- "Lieutenant since day 0"). mode "for" -> "for 12 days"; otherwise -> "12 days ago" / "1 day ago" / "today".
function A.CorpsDaysWord(d, now, mode)
    d, now = tonumber(d), tonumber(now) or (A.GameDay and tonumber(A.GameDay())) or 0
    if not d then return "" end
    local n = math.max(0, math.floor(now - d))
    if mode == "for" then return (n == 1) and "for 1 day" or ("for " .. n .. " days") end
    if n == 0 then return "today" end
    return (n == 1) and "1 day ago" or (n .. " days ago")
end
function A.CorpsFile(st, token, officers, ctx)
    ctx = ctx or {}
    local o = byToken(officers)[token]
    if not o then return nil end
    local f = { token = token, o = o, name = o.name }
    local L = A.CorpsLayout and A.CorpsLayout()
    local bid = type(st) == "table" and st.by and st.by[token] or nil
    local occ = bid and st.seat[bid] or nil
    local rank = A.CorpsRankOf and A.CorpsRankOf(o, ctx.registry) or "lieutenant"
    f.rank, f.billet, f.acting = rank, bid, occ and occ.a or false
    -- an acting officer is read by the seat he holds ("COMMODORE (ACTING)"), not his substantive rank
    local shown = (occ and occ.a and bid and L and L.byId[bid]) and L.byId[bid].rank or rank
    f.rankLine = string.upper(title(shown)) .. ((occ and occ.a) and " (ACTING)" or "") .. (bid and L and L.byId[bid] and (" - " .. string.upper(L.byId[bid].scope)) or "")
    f.medallion = A.CorpsMedallion(o.race, (occ and occ.a) and "acting" or "conf")
    f.status = A.CorpsStatusOf(o)
    f.ship = tostring(o.ship or "") .. ((o.id and o.id ~= "") and (" (" .. o.id .. ")") or "")
    f.force = o.force
    local day = tonumber(ctx.day) or 0
    if occ then
        local held = math.max(0, day - (tonumber(occ.d) or day))
        f.tour = (occ.a and "Acting for " or "In post for ") .. held .. (held == 1 and " day" or " days")
            .. (A.CorpsKept(st, bid, day) and ", by your decision" or "")
    end
    local rec = type(ctx.honours) == "table" and ctx.honours[token] or nil
    f.ribbons = (rec and A.HonoursRack) and A.HonoursRack(rec) or {}
    local vet = A.VetParse and A.VetParse(o.vet) or nil
    f.command = bid and A.CorpsCommandForce(st, bid, officers) or o.force
    local own = CLS[tostring(o.cls)] and 1 or 0   -- his own ship is in the count only when its class is known
    local under = bid and math.max(0, (f.command.total or 0) - own) or ((o.force and o.force.total) or o.subs or 0)
    -- GH #119 (seen 2026-10-29): a seated officer's SHIPS UNDER is the corps chain's whole force under his seat (the billets below and
    -- his own fleet), while he speaks of the ships attached to his own ship ("no vessels attached" beside SHIPS UNDER 2). Both are
    -- true; the file says which is which: the chain's count, and his own wing beside it when they differ.
    local ownWing = (type(o.force) == "table" and tonumber(o.force.total)) or tonumber(o.subs) or 0   -- the chain's own count of his fleet
    f.record = { { k = "BATTLES", v = vet and tostring(vet.battles) or "0" }, { k = "KILLS", v = vet and tostring(vet.kills) or "0" },
                 { k = "SHIPS UNDER", v = tostring(under) .. ((bid and ownWing ~= under) and (" (" .. ownWing .. " own)") or "") } }
    f.skills = {}
    if type(o.skills) == "table" then
        for _, s in ipairs({ { "piloting", "Piloting" }, { "management", "Management" }, { "morale", "Morale" }, { "boarding", "Boarding" } }) do
            f.skills[#f.skills + 1] = { k = s[2], v = tonumber(o.skills[s[1]]) or 0 }
        end
        f.combined = tonumber(o.skills.combined)
    end
    -- career: his promotions on record, then his current post
    f.career = {}
    if rec and type(rec.promos) == "table" then
        for _, p in ipairs(rec.promos) do   -- newest first, as the record keeps them
            f.career[#f.career + 1] = { r = title(p.to), d = A.CorpsDaysWord(p.d, day) }
        end
    end
    if #f.career == 0 then
        -- a rank held since the record was opened was held before it: the record cannot say for how long
        local held = rec and tonumber(rec.rankSince or rec.since)
        local opened = rec and tonumber(rec.since) or 0
        f.career[1] = { r = title(rank), d = (not held) and "" or ((held <= opened) and "since your records began" or A.CorpsDaysWord(held, day, "for")) }
    end
    -- bonds
    f.bonds = {}
    for _, b in ipairs(ctx.bonds or {}) do
        if b.a == token or b.b == token then
            local other = (b.a == token) and b.bn or b.an
            local t = (b.kind == "mentor") and ((b.a == token) and "Mentor to" or "Protege of") or ((b.kind == "rivalry") and "Rival of" or "Served with")
            f.bonds[#f.bonds + 1] = { kind = b.kind, t = t, who = tostring(other) .. ((b.kind == "rivalry") and (" - " .. tostring(b.label)) or "") }
        end
    end
    -- the watch: counter-intelligence files that name him
    f.watch = {}
    for _, p in pairs(type(ctx.poi) == "table" and ctx.poi or {}) do
        local named = false
        for _, tk in ipairs(p.tks or {}) do if tk == token then named = true end end
        for _, w in ipairs(p.who or {}) do if w == o.name then named = true end end
        if named then f.watch[#f.watch + 1] = anAgent(p.on, p.o) .. " tried them" .. ((tonumber(p.n) or 1) > 1 and " more than once" or "") .. "; they reported it." end
        if type(p.case) == "table" and p.case.tk == token and p.st == "pursued" then
            local ag = anAgent(p.on, p.o)
            f.watch[#f.watch + 1] = "Running the case on " .. ag:sub(1, 1):lower() .. ag:sub(2) .. "."
        end
    end
    return f
end

-- CLAUDE CORPS-RP-1 R1 (Ken 2026-11-24): "any miner, trader, builder ship, by default should be considered civilians".
-- SETTINGS > MILITARY > PROMOTIONS "Civilian pilots in promotion lists": 1 SHOWN (default) / 2 HIDDEN. The flag itself is
-- the census's (A.CorpsIsCivilian, Gemini); an unknown row is never hidden. -> candidates shown, how many were left out
A.CORPS_CIV = A.CORPS_CIV or { hide = 1 }
function A.CorpsCandidatesShown(st, id, officers, registry)
    local all = A.CorpsCandidates(st, id, officers, registry)
    if tonumber(A.CORPS_CIV.hide) ~= 2 or type(A.CorpsIsCivilian) ~= "function" then return all, 0 end
    local out, hid = {}, 0
    for _, c in ipairs(all) do
        local ok, civ = pcall(A.CorpsIsCivilian, c.o)
        if ok and civ == true then hid = hid + 1 else out[#out + 1] = c end
    end
    return out, hid
end

log("aic_corps_board.lua loaded")
