-- aic_dossier_board.lua - UI-20 THE DOSSIER BOARD, the facts (the approved "AiLive UI - Every Screen" canvas, Dossier board: where
-- you stand with each realm). Pure: every function takes the stores it reads and returns plain rows; aic_dossier_boardui.lua
-- draws them. Who reads it: the DOSSIER tab (BOARD look), the player. Every word comes from an owner:
--   REALMS            HubFactions (the engine relation, its band, your representative there); the engine's known flag
--   BETWEEN YOU       the grounds ledger (aic_harms.lua HarmsFor): what you did to them and what they did to you - a harm against
--                     you only once you learned of it (HarmsKnownAt); and their council's sittings that involve you
--   PEOPLE            your correspondents there (the initiative index: name, bond)
--   WHAT THEY KNOW    only what your counter-intelligence found: approaches your officers reported, by an agent whose masters
--                     are established (aic_ci.lua p.att) - a secret they hold that you never found out is never listed
-- No relation history is kept, so the canvas's week bars and "-1 today" are not drawn (UI-20 gap a).
-- SETTINGS > OTHER > INTERFACE "Dossier screen": BOARD (default) / CLASSIC (today's tab, unchanged).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.DOSB = A.DOSB or { look = 1 }
A.DOSB.MAX_REC, A.DOSB.MAX_PEOPLE, A.DOSB.MAX_KNOWS = 14, 8, 6
-- DEC-99 (Ken 2026-11-04) SETTINGS > POLITICAL > DIPLOMACY "DOSSIER CHRONICLE shows": 1 THE LONG RECORD (default) / 2 THEIR SIDE OF THE STORY
A.DOSB.chron = A.DOSB.chron or 1
A.DOSB.MAX_CHRON = 160

local function s(x) return tostring(x == nil and "" or x) end
local NO_TALKS = { xenon = true, khaak = true }

-- ---------------------------------------------------------------- REALMS
-- facs = HubFactions(); known(id) = the engine's word that you know the realm (vanilla IsFactionKnown; nil: a realm counts once
-- someone there has spoken with you). A realm you know is on the ruler with its standing whether or not anyone there has spoken
-- with you - the game's own faction screen shows it too (live 176: Argon was "never met" in Argon Prime). A realm you have not met
-- is only COUNTED: its name stays in the fog. -> rows (known, by standing), the number not met, known no-diplomacy names
function A.DosRealms(facs, known)
    local met, never, none = {}, 0, {}
    for _, f in ipairs(type(facs) == "table" and facs or {}) do
        if type(f) == "table" then
            local k
            if known then k = known(s(f.id)) == true else k = f.contact == true end
            if not k then never = never + 1
            elseif NO_TALKS[s(f.id)] then none[#none + 1] = s(f.name)
            else
                local v = tonumber(f.shown) or 0
                local col = (v >= 5) and "good" or ((v > -5) and "accent" or ((v > -20) and "warn" or "bad"))
                met[#met + 1] = { id = s(f.id), name = s(f.name), val = v, word = s(f.word), rep = f.rep and s(f.rep) or nil,
                                  frac = tonumber(f.frac) or 0.5, col = col }
            end
        end
    end
    table.sort(met, function(a, b) if a.val ~= b.val then return a.val > b.val end return a.name < b.name end)
    return met, never, none
end

-- POPULARITY (Ken 2026-11-06): what a realm's PEOPLE think of you - in words, never a number (you hear the mood in their bars and on
-- their news, you do not see a poll). standing = W2 opinion of the commander (aic_patronage CommanderStanding); outshone = their people
-- think better of you than of their own government (CrownOutshone). -> line, tone (or nil when they have no opinion of you yet)
function A.DosPeopleMood(fac, standing, outshone)
    local v = tonumber(standing) or 0
    if math.abs(v) < 5 then return nil end   -- live 337: a 500k gift (+10) faded to 9.98 within minutes and vanished at 10
    local w
    if v >= 60 then w = "Their people speak of you warmly - many would follow you."
    elseif v >= 20 then w = "Their people have warmed to you."
    elseif v > 0 then w = "Their people think kindly of you."
    elseif v <= -60 then w = "Their people are furious with you."
    elseif v <= -20 then w = "Their people have turned against you."
    else w = "Their people are wary of you." end
    if outshone and v > 0 then w = w .. " They think better of you than of their own government." end
    return w, (v > 0) and "good" or "bad"
end

-- pure (FIX6 pairing, Codex 2026-11-05): who you have met is still being read after a load or /reloadui - the contact owner
-- (A.ContactIndexState, Codex) reports available=false. Until it is read the board must not say you never spoke (live 265:
-- "You have not spoken yet" about Viv Fisty right after a reload). No owner (before FIX6): false, today's wording.
function A.DosContactsPending(stateFn)
    if type(stateFn) ~= "function" then return false end
    local ok, st = pcall(stateFn)
    return ok and type(st) == "table" and st.available == false
end

-- ---------------------------------------------------------------- BETWEEN YOU
-- harmsFor = A.HarmsFor, knownAt = function(victim, h) -> time the victim learned of it, phrase = A.HarmsPhrase, ago = A.HarmsAgo
-- book = the councils' book (aic_influence.lua). -> rows newest first, and whether the ledger was readable
function A.DosRecord(fac, harmsFor, knownAt, phrase, ago, now, book, nameOf, max)
    max = tonumber(max) or A.DOSB.MAX_REC
    now = tonumber(now) or 0
    local rows, ready = {}, harmsFor ~= nil
    local function agoOf(t) return (ago and ago(math.max(0, now - (tonumber(t) or 0)))) or "" end
    if harmsFor then
        local byYou = harmsFor(fac, "player") or nil
        local onYou = harmsFor("player", fac) or nil
        if byYou == nil and onYou == nil then ready = false end
        for _, h in ipairs(byYou or {}) do
            local heard = knownAt and (tonumber(knownAt(fac, h)) or 0) <= now
            rows[#rows + 1] = { t = tonumber(h.t) or 0, dir = "BY YOU", col = "warn",
                                text = (phrase and phrase(h, "acc")) or s(h.k),
                                note = heard and "on their record" or "word has not reached them yet", when = agoOf(h.t) }
        end
        for _, h in ipairs(onYou or {}) do
            -- fog of war: you learn of a harm against you when word reaches you, not when it happened
            if not knownAt or (tonumber(knownAt("player", h)) or 0) <= now then
                rows[#rows + 1] = { t = tonumber(h.t) or 0, dir = "AGAINST YOU", col = "bad",
                                    text = (phrase and phrase(h, "we")) or s(h.k), note = "", when = agoOf(h.t) }
            end
        end
    end
    for _, e in ipairs(type(book) == "table" and book or {}) do
        if type(e) == "table" and not e.held and e.kind ~= "hold" and ((e.fac == fac and e.target == "player") or (e.fac == "player" and e.target == fac)) then
            rows[#rows + 1] = { t = tonumber(e.t) or 0, dir = "COUNCIL", col = "accent",
                                text = ((A.InfluenceMove and A.InfluenceMove(e.kind, e.target)) or s(e.kind)),
                                note = e.out and ((A.InfluenceNames and A.InfluenceNames(e.out)) or s(e.out)) or "no word back yet", when = agoOf(e.t) }
        end
    end
    table.sort(rows, function(a, b) return a.t > b.t end)
    while #rows > max do table.remove(rows) end
    return rows, ready
end

-- ---------------------------------------------------------------- PEOPLE YOU KNOW THERE
-- idx = the initiative index (tk, tg name, fid faction name, b bond, inf informant). -> rows, closest first
function A.DosPeople(idx, facName, max)
    max = tonumber(max) or A.DOSB.MAX_PEOPLE
    local out = {}
    for _, e in ipairs(type(idx) == "table" and idx or {}) do
        if type(e) == "table" and s(e.fid) == s(facName) and s(e.tg) ~= "" then
            local b = tonumber(e.b) or 0
            out[#out + 1] = { name = s(e.tg), bond = b, tk = s(e.tk),
                              note = ((b >= 60) and "close to you" or ((b >= 25) and "on good terms" or "barely knows you"))
                                  .. ((tonumber(e.inf) == 1) and " - passes you word" or "") }
        end
    end
    table.sort(out, function(a, b) if a.bond ~= b.bond then return a.bond > b.bond end return a.name < b.name end)
    while #out > max do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------- WHAT THEY KNOW ABOUT YOU
-- poi = the persons-of-interest file (aic_ci.lua): o owner, att masters established, nm, who (officers approached), after (what
-- they were after), st status, n reports, d last day. -> rows: only approaches by agents whose masters you have established
function A.DosKnows(poi, fac, max)
    max = tonumber(max) or A.DOSB.MAX_KNOWS
    local out = {}
    for _, p in pairs(type(poi) == "table" and poi or {}) do
        if type(p) == "table" and s(p.o) == s(fac) and p.att then
            local who = type(p.who) == "table" and table.concat(p.who, ", ") or ""
            local after = type(p.after) == "table" and table.concat(p.after, "; ") or ""
            out[#out + 1] = { d = tonumber(p.d or p.d0) or 0,
                              what = (s(p.nm) ~= "" and (s(p.nm) .. ", their agent, ") or "Their agent ")
                                  .. "approached " .. ((who ~= "") and who or "your officers")
                                  .. ((after ~= "") and (" after " .. after) or ""),
                              how = s(p.st) .. " - reported " .. (tonumber(p.n) or 1) .. ((tonumber(p.n) == 1) and " time" or " times") }
        end
    end
    table.sort(out, function(a, b) return a.d > b.d end)
    while #out > max do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------- THE CHRONICLE (DEC-99, Ken approved 2026-11-04)
-- CHRONICLE on the board swaps BETWEEN YOU - THE RECORD (the newest 14) for the whole history the mod keeps between you and
-- this realm, oldest first. No model call and no new store: only what the owners already hold.
--   THE LONG RECORD (chron 1)         the grounds ledger either way - every harm still held and the exact folded totals of older
--                                     ones (a harm past the ledger's keep leaves storage: only its ARCHIVE line in the log stays),
--                                     their council's sittings that concerned you, the named battles you both fought in (each
--                                     side's own name, the engine's losses) and the warships they bought from you or you gave
--                                     them (that ledger keeps no dates: listed after the dated lines).
--   THEIR SIDE OF THE STORY (chron 2) only what reached them. Each harm by you is weighed the way their council can weigh it
--                                     NOW - the ledger's own classification (HarmsClassify), told to you; a battle carries THEIR
--                                     name for it. What has not reached them is listed apart: it is yours to know. Rumours and
--                                     misattributed acts are recorded nowhere (the ledger refuses them), so "believed but wrong"
--                                     is not drawn - a recorded gap, not a guess.
-- st = { harms = function(on) -> that victim's held list (folded entries f = 1 included), knownAt = function(victim, h) -> time,
--        phrase = A.HarmsPhrase, ago = A.HarmsAgo, now, book = the councils' book, battles = list, deals = list,
--        classify = function(h) -> code or nil (nil: grounds for a warning) }

-- the ledger's code for a harm by you, said from their side to you (a fact about what their council can do with it, never advice)
local WEIGH = {
    [false]    = { "HELD AGAINST YOU", "bad", "grounds for a warning to you" },
    answered   = { "ANSWERED", "warn", "they have warned you over it" },
    ultimatum  = { "IN THEIR ULTIMATUM", "bad", "a reason in their ultimatum to you" },
    defied     = { "DEFIED", "bad", "you defied their warning over it" },
    lapsed     = { "LAPSED", "label", "their warning over it lapsed unanswered" },
    settled    = { "SETTLED", "good", "a quarrel of this kind with you was settled" },
    old        = { "FADED", "label", "too old for them to answer now" },
    never      = { "NOT HELD", "good", "on their record, not held against you" },
    atwar      = { "COST OF WAR", "label", "a cost of the war between you, not a grievance" },
    atwar_then = { "COST OF WAR", "label", "it happened while you were at war" },
    ally       = { "SET ASIDE", "good", "set aside: you are allied" },
    vassal     = { "SET ASIDE", "good", "set aside: sworn by oath" },
    locked     = { "SET ASIDE", "label", "set aside: the relation is fixed" },
    floor      = { "TOO SMALL", "label", "too small for them to answer" },
}
function A.DosWeigh(code)
    local key = code
    if key == nil then key = false end   -- nil = grounds (the and/or idiom would turn false back into nil)
    local w = WEIGH[key]
    if w then return w[1], w[2], w[3] end
    if code == "unknown_yet" then return "NOT YET HEARD", "label", "word has not reached them yet" end
    return "ON THEIR RECORD", "label", "on their record; they cannot answer it now"
end

local function folded(h, ago, now)
    local n = tonumber(h.n) or 1
    if tonumber(h.f) == 1 and n > 1 then
        return n .. " times, " .. ((ago and ago(math.max(0, now - (tonumber(h.t0) or tonumber(h.t) or 0)))) or "") .. " to "
            .. ((ago and ago(math.max(0, now - (tonumber(h.t) or 0)))) or "")
    end
    return nil
end

-- -> rows oldest first { t, when, dir, col, text, note, weigh }, apart (their side: harms by you they have not heard of), ready,
--    dropped (how many of the oldest were left out past MAX_CHRON)
function A.DosChronicle(fac, mode, st)
    st = type(st) == "table" and st or {}
    mode = (tonumber(mode) == 2) and 2 or 1
    local now = tonumber(st.now) or 0
    local ago = st.ago
    local function agoOf(t) return (ago and ago(math.max(0, now - (tonumber(t) or 0)))) or "" end
    local rows, apart, ready = {}, {}, st.harms ~= nil
    if st.harms then
        local onThem, onYou = st.harms(fac), st.harms("player")
        if onThem == nil and onYou == nil then ready = false end
        for _, h in ipairs(onThem or {}) do
            if h.by == "player" then
                local heard = st.knownAt and (tonumber(st.knownAt(fac, h)) or 0) <= now
                local span = folded(h, ago, now)
                local r = { t = tonumber(h.t) or 0, when = agoOf(h.t), dir = "BY YOU", col = "warn",
                            text = ((st.phrase and st.phrase(h, "acc")) or s(h.k)) .. (span and (" (" .. span .. ")") or "") }
                if mode == 1 then
                    r.note = heard and "on their record" or "word has not reached them yet"
                    rows[#rows + 1] = r
                elseif heard then
                    local code = "facts"
                    if st.classify then code = st.classify(h) end
                    r.weigh, r.col, r.note = A.DosWeigh(code)
                    rows[#rows + 1] = r
                else
                    r.note = "they have not heard of it"
                    apart[#apart + 1] = r
                end
            end
        end
        for _, h in ipairs(onYou or {}) do
            -- fog of war both ways: a harm against you is on your record once word reached you
            if h.by == fac and (not st.knownAt or (tonumber(st.knownAt("player", h)) or 0) <= now) then
                local span = folded(h, ago, now)
                rows[#rows + 1] = { t = tonumber(h.t) or 0, when = agoOf(h.t), dir = "AGAINST YOU", col = "bad",
                                    text = ((st.phrase and st.phrase(h, "we")) or s(h.k)) .. (span and (" (" .. span .. ")") or ""), note = "" }
            end
        end
    end
    for _, e in ipairs(type(st.book) == "table" and st.book or {}) do
        if type(e) == "table" and not e.held and e.kind ~= "hold" and ((e.fac == fac and e.target == "player") or (e.fac == "player" and e.target == fac)) then
            rows[#rows + 1] = { t = tonumber(e.t) or 0, when = agoOf(e.t), dir = "COUNCIL", col = "accent",
                                text = ((A.InfluenceMove and A.InfluenceMove(e.kind, e.target)) or s(e.kind)),
                                note = e.out and ((A.InfluenceNames and A.InfluenceNames(e.out)) or s(e.out)) or "no word back yet" }
        end
    end
    for _, b in ipairs(type(st.battles) == "table" and st.battles or {}) do
        if type(b) == "table" and type(b.lost) == "table" and type(b.kill) == "table"
            and (b.lost.player or b.kill.player) and (b.lost[fac] or b.kill[fac]) then
            local names = type(b.names) == "table" and b.names or {}
            local theirs, ours = names[fac], names.player
            local title
            if mode == 2 then
                title = theirs and ("'" .. s(theirs) .. "', as they call it") or ("the battle in " .. s(b.sec))
            else
                title = ours and ("'" .. s(ours) .. "'") or ("the battle in " .. s(b.sec))
                if theirs and theirs ~= ours then title = title .. " - they call it '" .. s(theirs) .. "'" end
            end
            rows[#rows + 1] = { t = tonumber(b.t) or 0, when = agoOf(b.t), dir = "BATTLE", col = "accent",
                                text = title .. " in " .. s(b.sec) .. ": you lost " .. (tonumber(b.lost.player) or 0) .. ", destroyed "
                                    .. (tonumber(b.kill.player) or 0) .. "; they lost " .. (tonumber(b.lost[fac]) or 0) .. ", destroyed "
                                    .. (tonumber(b.kill[fac]) or 0),
                                note = "both of you fought there" }
        end
    end
    local mrows, shipSold = A.DosMoneyRows(st.money, st.realmName, st.people, mode, now, ago)
    for _, r in ipairs(mrows) do rows[#rows + 1] = r end
    table.sort(rows, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.text < b.text end)
    table.sort(apart, function(a, b) return a.t < b.t end)
    local max = tonumber(st.max) or A.DOSB.MAX_CHRON
    local dropped = 0
    while #rows > max do table.remove(rows, 1); dropped = dropped + 1 end   -- the oldest go first; the view says how many
    -- the warship ledger keeps no dates: after the dated lines, in the order they were struck
    for _, d in ipairs((not shipSold and type(st.deals) == "table") and st.deals or {}) do   -- a dated ledger row tells the sale already
        if type(d) == "table" then
            local txt = (d.kind == "gift") and ("you gave them " .. s(d.ids) .. " for nothing")
                or ("they bought " .. s(d.ids) .. " from you for " .. math.floor(tonumber(d.price) or 0) .. " Cr")
            rows[#rows + 1] = { t = -1, when = "date not kept", dir = "SHIPS", col = "good", text = txt, note = "engine-confirmed" }
        end
    end
    return rows, apart, ready, dropped
end

-- live 258 (2026-11-05): POWER > TRADE BY CAUSE showed "a negotiated settlement, to Alliance of the Word, -1.00M Cr" while the
-- DOSSIER said "Nothing has passed between you on record" for that realm. The money ledger (aic_ledger.lua, #784) keeps every
-- credit AiLive moved on your account with its cause and counterparty (MD Money_log: a realm's knownname, or the person you
-- paid). Here: the rows with this realm, or a person of theirs you dealt with (the initiative index), dated by its own clock.
function A.DosCr(n)
    local v = string.format("%d", math.floor((tonumber(n) or 0) + 0.5))
    return (v:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) .. " Cr"
end
-- money = ledger rows { d, t | day, why, who }; realmName = the realm's display name; people = { [name] = true } -> rows, sawShipSale
function A.DosMoneyRows(money, realmName, people, mode, now, ago)
    realmName, people, now = s(realmName), (type(people) == "table") and people or {}, tonumber(now) or 0
    local out, ship = {}, false
    for _, m in ipairs(type(money) == "table" and money or {}) do
        local d = type(m) == "table" and tonumber(m.d) or nil
        local who = type(m) == "table" and s(m.who) or ""
        if d and d ~= 0 and who ~= "" and (who == realmName or people[who]) then
            local t = tonumber(m.t) or ((tonumber(m.day) or 0) * 3600)
            local why, cr = s(m.why), A.DosCr(math.abs(d))
            if why:sub(1, 14) == "a warship sold" then ship = true end
            local them = (who == realmName)
            local txt = (d < 0) and ("you paid " .. (them and "them" or who) .. " " .. cr .. " - " .. why)
                or ((them and "they" or who) .. " paid you " .. cr .. " - " .. why)
            local r = { t = t, when = (ago and ago(math.max(0, now - t))) or "", dir = "MONEY", col = (d > 0) and "good" or "warn", text = txt, note = "" }
            if tonumber(mode) == 2 then r.weigh, r.col, r.note = "AGREED", "accent", "they were party to it" end
            out[#out + 1] = r
        end
    end
    return out, ship
end

-- live #1106b359: the Paranid council sat three times today (C-436, C-449, C-460), each a hold, and the DOSSIER said "Their council
-- has not sat on record" - InfBoardRecord counts a hold, never lists it. Pure: the realm's OWN sittings in the book, holds included.
-- -> { n = sittings, held = how many held, last = { t, held } } (last = the newest of its own sittings)
function A.DosOwnSittings(book, fac)
    local out = { n = 0, held = 0 }
    for i = #(type(book) == "table" and book or {}), 1, -1 do
        local e = book[i]
        if type(e) == "table" and e.fac == fac then
            out.n = out.n + 1
            local h = (e.held or e.kind == "hold") and true or false
            if h then out.held = out.held + 1 end
            if not out.last then out.last = { t = tonumber(e.t) or 0, held = h, out = e.dissent and e.out or nil } end   -- 542 E3
        end
    end
    return out
end
-- pure: the realm line's words. moveRow = its newest MOVE (InfBoardRecord row) or nil; own = DosOwnSittings; ago(sec) -> "2 h ago"
function A.DosCouncilLine(moveRow, own, now, ago)
    local function when(t) return (ago and ago(math.max(0, (tonumber(now) or 0) - (tonumber(t) or 0)))) or "" end
    own = own or { n = 0, held = 0 }
    if own.last and own.last.held then
        -- 643 (live 642: "...more information essential.. Their last move"): the dissent brings its own full stop
        local held = "Their council, last sitting " .. when(own.last.t) .. ": "
            .. ((own.last.out and (tostring(own.last.out):gsub("[%.%s]+$", ""))) or "held - no move made")   -- 542 E3: the dissent, when it gave one
        if moveRow then return held .. ". Their last move, " .. moveRow.when .. ": " .. (moveRow.move or moveRow.what) .. " - " .. moveRow.out .. "." end
        return held .. ((own.n > 1) and (" (" .. own.n .. " sittings on record, every one held).") or ".")
    end
    if moveRow then return "Their council, last sitting " .. moveRow.when .. ": " .. (moveRow.move or moveRow.what) .. " - " .. moveRow.out .. "." end
    return "Their council has not sat on record."
end

-- CLAUDE SECTOR-ROLES-1 UI (918): THEIR SPACE - how a realm's own sectors stand, from A.SectorRoles(fac) (Gemini's census;
-- fog of war is applied inside the getter, so only sectors the player knows appear). view = the getter's table or nil.
-- Returns { {text, tone} }; tone is a TONE key the drawer maps (bad / warn / accent / label).
local SPACE_ROLES = {
    { "critical",  "CRITICAL",  "bad" },
    { "contested", "CONTESTED", "warn" },
    { "border",    "BORDER",    "accent" },
    { "core",      "CORE",      "label" },
}
function A.DosSpaceLines(view, maxNames)
    maxNames = tonumber(maxNames) or 5
    if type(view) ~= "table" or view.available ~= true then
        return { { text = "  Nothing is known of their space yet.", tone = "label" } }
    end
    local out = {}
    for _, r in ipairs(SPACE_ROLES) do
        local names = type(view[r[1]]) == "table" and view[r[1]] or {}
        if #names > 0 then
            local shown = {}
            for i = 1, math.min(#names, maxNames) do shown[#shown + 1] = s(names[i]) end
            local more = (#names > maxNames) and (" and " .. (#names - maxNames) .. " more") or ""
            out[#out + 1] = { text = "  " .. r[2] .. ": " .. table.concat(shown, ", ") .. more, tone = r[3] }
        end
    end
    if #out == 0 then out[1] = { text = "  You know none of their sectors.", tone = "label" } end
    return out
end

if DebugError then DebugError("[AICHAT][DOSB] aic_dossier_board.lua loaded") end
