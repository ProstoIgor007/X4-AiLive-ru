-- aic_influence_board.lua - UI-19 THE INFLUENCE BOARD, the facts (the approved "AiLive UI - Every Screen" canvas, Influence
-- board: the councils). Pure: every function takes the stores it reads and returns plain rows; aic_influence_boardui.lua draws
-- them. Who reads it: the INFLUENCE tab (BOARD look), the player. Every word comes from an owner:
--   THE REALMS       each realm's pressure against the convening line (aic_strategy.lua _stratSt: pressure, why, last, griev,
--                    queue, nextAt; STRAT_CFG.thresh), at war or not (the census picture's own wars, A._strat[fac].wars)
--   COUNCIL RECORD   the councils' book (aic_influence.lua): the move, what became of it, why they sat, what they said in public
--   OPEN BUSINESS    offers in the book that still stand (offerOpen, not lapsed), with the time they have left
--   WORD AND DEED    bluffs EXPOSED (s.exposed / s.exposedLast) - public record, told in the news
--   WAR-WEARINESS    realms at war (the census picture), in the conditions' own words - only through ConditionsTabWord /
--                    ConditionsTabLine: the conditions store has one writer and no other reader (conditionsgate)
-- FOG OF WAR: a council's private assessment (e.assess) and a bluff nobody has exposed are never shown - the player has no agent
-- inside any council. A bluff that WORKED is not shown either: nobody but its council knows it was one.
-- SETTINGS > POLITICAL > COUNCILS "Influence screen": BOARD (default) / CLASSIC (the three folding columns, unchanged).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.INFB = A.INFB or { look = 1 }
A.INFB.MAX_REC, A.INFB.MAX_OPEN, A.INFB.MAX_ROWS = 24, 6, 6

local function s(x) return tostring(x == nil and "" or x) end
local function nm(nameOf, id)
    if id == nil or id == "" or id == "none" then return nil end
    if id == "player" then return "you" end
    return (nameOf and nameOf(id)) or (A.FactionName and A.FactionName(id)) or tostring(id)
end
local function names(text) return (A.InfluenceNames and A.InfluenceNames(text)) or s(text) end
local function ago(sec) return (A.InfluenceAgo and A.InfluenceAgo(sec)) or (math.floor((tonumber(sec) or 0) / 60) .. " min ago") end

-- pure: "~4 min" / "~2 h" / "now"
function A.InfBoardLeft(sec)
    sec = tonumber(sec)
    if not sec then return nil end
    if sec <= 30 then return "now" end
    if sec < 5400 then return "~" .. math.max(1, math.floor(sec / 60 + 0.5)) .. " min" end
    return "~" .. math.floor(sec / 3600 + 0.5) .. " h"
end

-- ---------------------------------------------------------------- THE REALMS
-- st = _stratSt, strat = the census picture (a realm in it has a council; its wars are public). -> rows, heaviest first
-- live 174: every realm is at war with the Xenon and the Kha'ak for ever - counted, every realm read AT WAR. A war is one with
-- another realm that sits a council (the conditions' own rule): never you, the Xenon, the Kha'ak or pirates.
local function warsOf(strat, fac)
    local p = type(strat) == "table" and strat[fac] or nil
    local out = {}
    for _, w in ipairs((type(p) == "table" and type(p.wars) == "table") and p.wars or {}) do
        local e = type(w) == "table" and s(w.enemy) or ""
        if e ~= "" and e ~= "player" and e ~= fac and strat[e] ~= nil then out[#out + 1] = w end
    end
    return out
end
-- pure: has any census come in since the game loaded? Before it, nobody's wars are known here.
function A.InfBoardCensused(strat) return type(strat) == "table" and next(strat) ~= nil end
function A.InfBoardRealms(st, strat, thresh, now, nameOf)
    st = type(st) == "table" and st or {}
    thresh = tonumber(thresh) or 50
    local anySeat = type(strat) == "table" and next(strat) ~= nil
    local seen, out = {}, {}
    local function add(fac)
        if seen[fac] or fac == "player" then return end
        seen[fac] = true
        local p = math.floor(math.max(0, math.min(100, tonumber((st.pressure or {})[fac]) or 0)))
        local seat = (not anySeat) or (strat[fac] ~= nil)
        local war = #warsOf(strat, fac) > 0
        local row = { fac = fac, code = s(fac):sub(1, 3):upper(), p = p, line = thresh, over = p >= thresh,
                      name = (type(strat) == "table" and strat[fac] and strat[fac].name) or nm(nameOf, fac) or fac }
        if not seat then
            row.state, row.col, row.p, row.note = "NO COUNCIL", "dim", 0, "never sits in council"
        else
            if (st.queue or {})[fac] then row.state, row.col = "CALLED", "warn"
            elseif war then row.state, row.col = "AT WAR", "bad"
            elseif p >= thresh then row.state, row.col = "OVER THE LINE", "warn"   -- live 174: 100 / 50 read BUILDING
            elseif p >= 20 then row.state, row.col = "BUILDING", "accent"
            else row.state, row.col = "CALM", "good" end
            local g = st.griev and st.griev[fac] and st.griev[fac][1]
            local last = st.last and tonumber(st.last[fac])
            -- SHOW-DONT-TELL-1 (505): the chip names the state; the note shows what it is about - never how the scheduler works
            if g and g.text then row.note = names(g.text)
            elseif last then row.note = "last sat " .. ago(math.max(0, (tonumber(now) or 0) - last))
            else row.note = "has not sat yet" end
        end
        out[#out + 1] = row
    end
    for fac in pairs(type(strat) == "table" and strat or {}) do add(fac) end
    for fac in pairs(st.pressure or {}) do add(fac) end
    local rank = { CALLED = 0, ["AT WAR"] = 1, ["OVER THE LINE"] = 2, BUILDING = 3, CALM = 4, ["NO COUNCIL"] = 5 }
    table.sort(out, function(a, b)
        if rank[a.state] ~= rank[b.state] then return rank[a.state] < rank[b.state] end
        if a.p ~= b.p then return a.p > b.p end
        return a.fac < b.fac
    end)
    return out
end

-- pure: the next sitting. The engine picks which called realm sits only when the sitting comes, so none is named here.
function A.InfBoardNext(st, now, enabled, thresh)
    st = type(st) == "table" and st or {}
    if enabled == false then return { text = "the councils are not sitting (SETTINGS)", called = 0 } end
    local n = 0
    for _, v in pairs(st.queue or {}) do if v then n = n + 1 end end
    local at = tonumber(st.nextAt)
    local left = at and A.InfBoardLeft(math.max(0, at - (tonumber(now) or 0))) or nil
    if n == 0 then
        local over = 0
        for _, p in pairs(st.pressure or {}) do if (tonumber(p) or 0) >= (tonumber(thresh) or 50) then over = over + 1 end end
        return { text = (over > 0) and ("none called yet - " .. over .. (over == 1 and " realm" or " realms") .. " over the line") or "no council called",
                 left = left, called = 0, over = over }
    end
    return { text = n .. (n == 1 and " realm" or " realms") .. " called", left = left, called = n }
end

-- ---------------------------------------------------------------- COUNCIL RECORD
local MOVE = { seek_peace = { "PEACE OFFER", "accent" }, accept_peace = { "PEACE", "good" }, refuse_peace = { "REFUSAL", "bad" },
               offer_alliance = { "ALLIANCE OFFER", "accent" }, accept_alliance = { "ALLIANCE", "good" },
               break_alliance = { "ALLIANCE BROKEN", "bad" }, declare_war = { "WAR", "bad" }, ultimatum = { "ULTIMATUM", "warn" },
               denounce = { "DENOUNCED", "warn" }, demand_reparations = { "DEMAND", "warn" }, surrender = { "SURRENDER", "good" },
               reinforce_front = { "REINFORCED", "warn" }, offer_protection = { "PROTECTION", "accent" },
               accept_protection = { "PROTECTION", "good" }, refuse_protection = { "PROTECTION", "dim" },
               renounce_protection = { "PROTECTION", "bad" },
               -- CLAUDE NONMIL-1 (live 409: the moves about you read as raw words on THE COURT)
               demand_stop_stories = { "DEMAND", "warn" }, demand_stop_gifts = { "DEMAND", "warn" },
               summon_commander = { "SUMMONS", "accent" }, spread_rumour = { "RUMOUR", "warn" },
               peace_on_payment = { "PEACE ON TERMS", "warn" } }   -- CLAUDE PEACE-1 s2
-- CLAUDE NONMIL-1: what a move about the commander is, in a sentence (THE COURT's WHEN THEY WERE HEARD)
local ABOUT_YOU = { demand_stop_stories = "a demand that you stop your stories", demand_stop_gifts = "a demand that you stop your gifts",
                    summon_commander = "a summons for you", spread_rumour = "a rumour about you", accept_protection = "taking your protection",
                    refuse_protection = "refusing your protection", renounce_protection = "renouncing your protection",
                    accept_peace = "peace with you", refuse_peace = "refusing peace with you", declare_war = "war on you",
                    offer_alliance = "an alliance with you", ultimatum = "an ultimatum to you", demand_reparations = "reparations from you",
                    peace_on_payment = "peace with you, if you pay reparations" }   -- CLAUDE PEACE-1 s2
function A.InfBoardAboutYou(kind)
    return ABOUT_YOU[s(kind)] or (s(kind):gsub("_", " "))
end
function A.InfBoardMove(kind)
    local m = MOVE[s(kind)]
    if m then return m[1], m[2] end
    return (s(kind):gsub("_", " ")):upper(), "label"
end

-- CLAUDE DEC-116: the answer window of one offer, measured on the board's clock. A delivered ultimatum runs its full window from
-- delivery (Codex's StratUltimatumDeadline, on the game clock, fixed at delivery); every other offer runs ttl from its sitting.
function A.InfBoardTtl(e, now, ttl)
    ttl = tonumber(ttl) or 86400
    if type(e) ~= "table" or e.kind ~= "ultimatum" or not A.StratUltimatumDeadline then return ttl end
    local okD, dl = pcall(A.StratUltimatumDeadline, A._stratSt, e.fac, e.target)
    local gn = A.GameSeconds and tonumber(A.GameSeconds())
    if not okD or not tonumber(dl) or not gn or gn <= 0 then return ttl end
    return ((tonumber(now) or 0) - (tonumber(e.t) or 0)) + (tonumber(dl) - gn)
end

-- pure: what became of one sitting, as a chip + its line. ttl = the offer answer window.
function A.InfBoardOutcome(e, now, ttl)
    e = type(e) == "table" and e or {}
    ttl = A.InfBoardTtl(e, now, ttl)   -- CLAUDE DEC-116
    local out = e.out
    local text = out and names(out) or nil
    if e.refused then return { chip = "FAILED", col = "bad", text = text } end
    if A.InfluenceLapsed and A.InfluenceLapsed(e, now, ttl) then
        return { chip = "LAPSED", col = "dim", text = (nm(nil, e.target) or "they") .. " never answered" }
    end
    if e.offerOpen then
        local left = A.InfBoardLeft((tonumber(ttl) or 86400) - ((tonumber(now) or 0) - (tonumber(e.t) or 0)))
        if e.target == "player" then return { chip = "WAITING ON YOU", col = "warn", text = text, left = left } end
        return { chip = "STANDING", col = "warn", text = text, left = left }
    end
    if out == nil then
        if e.envoy then return { chip = "ON THE WAY", col = "accent", text = names(e.envoy) } end
        return { chip = "NO WORD YET", col = "dim", text = "orders sent - no word back yet" }
    end
    local o = s(out)
    if o:find("never took effect", 1, true) or o:find("never arrived", 1, true) then return { chip = "NEVER ARRIVED", col = "bad", text = text } end
    if o:find("^set aside") then return { chip = "SET ASIDE", col = "dim", text = text } end
    if o:find(" - refused by ", 1, true) or o:find("^refused") then return { chip = "REFUSED", col = "bad", text = text } end
    if o:find(" - accepted by ", 1, true) or o == "sworn" then return { chip = "ACCEPTED", col = "good", text = text } end
    if o:find("awaited", 1, true) then return { chip = (e.target == "player") and "WAITING ON YOU" or "STANDING", col = "warn", text = text } end
    return { chip = "DONE", col = "good", text = text }
end

-- pure: the record, newest first. filter = a realm id (its own sittings and those aimed at it). A sitting that held is not a
-- move: it is counted (held), never listed as one. -> rows, held, total shown
function A.InfBoardRecord(book, filter, now, ttl, nameOf, max)
    max = tonumber(max) or A.INFB.MAX_REC
    local rows, held = {}, 0
    for i = #(book or {}), 1, -1 do
        local e = book[i]
        if type(e) == "table" and (filter == nil or filter == "" or e.fac == filter or e.target == filter) then
            if e.kind == "hold" and type(e.dissent) == "string" and e.dissent ~= "" and #rows < max then
                -- CLAUDE 542 DEAD-WORLD E3: a hold that says who argued for acting is a story - it gets its own row
                local who = nm(nameOf, e.fac) or "?"
                local fold, why = {}, {}
                for _, r in ipairs((A.InfluenceWhy and A.InfluenceWhy(e.why, 3)) or e.why or {}) do why[#why + 1] = names(r) end
                if #why > 0 then fold[#fold + 1] = { k = "WHY THEY SAT", v = table.concat(why, "; ") } end
                if e.said and e.said ~= "" then fold[#fold + 1] = { k = "WHAT THEY SAID", v = "\"" .. s(e.said) .. "\"", quote = true } end
                rows[#rows + 1] = {
                    ref = s(e.ref), fac = e.fac, chip = "HELD", col = "dim", heldRow = true,
                    when = e.t and ago(math.max(0, (tonumber(now) or 0) - (tonumber(e.t) or 0))) or "",
                    move = "held its hand", what = who .. ": held its hand",
                    out = "NO MOVE", outCol = "dim", outText = names(s(e.dissent)), fold = fold }
            elseif e.held or e.kind == "hold" then held = held + 1
            elseif #rows < max then
                local chip, col = A.InfBoardMove(e.kind)
                local oc = A.InfBoardOutcome(e, now, ttl)
                local who = nm(nameOf, e.fac) or "?"
                local tgt = nm(nameOf, e.target)
                local fold = {}
                local why = {}
                for _, r in ipairs((A.InfluenceWhy and A.InfluenceWhy(e.why, 3)) or e.why or {}) do why[#why + 1] = names(r) end
                if #why > 0 then fold[#fold + 1] = { k = "WHY THEY SAT", v = table.concat(why, "; ") } end
                if e.said and e.said ~= "" then fold[#fold + 1] = { k = "WHAT THEY SAID", v = "\"" .. s(e.said) .. "\"", quote = true } end
                if e.envoy then fold[#fold + 1] = { k = "THE ENVOY", v = names(e.envoy) } end
                if e.answers then fold[#fold + 1] = { k = "ANSWERING", v = s(e.answers) } end
                if e.answeredBy then fold[#fold + 1] = { k = "ANSWERED AT", v = s(e.answeredBy) } end
                -- live 174: "A -> B: seek peace with B" named the target twice; the move already names it
                local move = (A.InfluenceMove and A.InfluenceMove(e.kind, e.target)) or (s(e.kind) .. ((tgt and tgt ~= "") and (" " .. tgt) or ""))
                rows[#rows + 1] = {
                    ref = s(e.ref), fac = e.fac, chip = chip, col = col,
                    when = e.t and ago(math.max(0, (tonumber(now) or 0) - (tonumber(e.t) or 0))) or "",
                    -- the move alone, for a panel that already names the realm (live 177: DOSSIER "Argon Federation: ..." under Argon)
                    move = move, what = who .. ": " .. move,
                    out = oc.chip, outCol = oc.col, outText = oc.text or "", left = oc.left, fold = fold }
            end
        end
    end
    return rows, held
end

-- ---------------------------------------------------------------- OPEN BUSINESS
-- pure: offers still standing, the soonest to lapse first; one aimed at you says how you answer it
function A.InfBoardOpen(book, now, ttl, nameOf, max)
    max = tonumber(max) or A.INFB.MAX_OPEN
    ttl = tonumber(ttl) or 86400
    local out, mine = {}, 0
    for i = #(book or {}), 1, -1 do
        local e = book[i]
        local oc = type(e) == "table" and A.InfBoardOutcome(e, now, ttl) or nil
        if oc and (oc.chip == "STANDING" or oc.chip == "WAITING ON YOU") then
            local forYou = e.target == "player"
            if forYou then mine = mine + 1 end
            local kind = A.InfBoardMove(e.kind)
            local rest = A.InfBoardTtl(e, now, ttl) - ((tonumber(now) or 0) - (tonumber(e.t) or 0))   -- CLAUDE DEC-116
            out[#out + 1] = { ref = s(e.ref), fac = s(e.fac), kind = kind .. (forYou and " - FOR YOU" or ""), mine = forYou, rest = rest,
                              left = (e.offerOpen and A.InfBoardLeft(rest)) and (A.InfBoardLeft(rest) .. " left") or "",
                              what = (nm(nameOf, e.fac) or "?") .. " -> " .. (nm(nameOf, e.target) or "?"),
                              terms = forYou and "Answer it by speaking with any of their officers." or (oc.text or "") }
        end
    end
    table.sort(out, function(a, b)
        if a.mine ~= b.mine then return a.mine end
        return (tonumber(a.rest) or 0) < (tonumber(b.rest) or 0)
    end)
    while #out > max do table.remove(out) end
    return out, mine
end

-- ---------------------------------------------------------------- WORD AND DEED
-- pure: whose public threats have proved hollow. EXPOSED only - public record; a bluff that worked stays its council's secret.
function A.InfBoardCredibility(st, nameOf, max)
    st = type(st) == "table" and st or {}
    max = tonumber(max) or A.INFB.MAX_ROWS
    local out = {}
    for fac, n in pairs(type(st.exposed) == "table" and st.exposed or {}) do
        n = tonumber(n) or 0
        if n > 0 then
            local last = type(st.exposedLast) == "table" and st.exposedLast[fac] or nil
            local by = type(last) == "table" and last.by or nil
            out[#out + 1] = { fac = fac, who = nm(nameOf, fac) or fac, n = n,
                              val = (n >= 3) and "DISTRUSTED" or "DOUBTED", col = (n >= 3) and "bad" or "warn",
                              pct = math.max(10, 100 - 25 * n),
                              why = n .. (n == 1 and " threat" or " threats") .. " exposed as a bluff"
                                  .. (by and (" - last by " .. ((by == "player") and "you" or (nm(nameOf, by) or by))) or "") }
        end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.fac < b.fac end)
    while #out > max do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------- WAR-WEARINESS
-- pure: realms at war, the longest war first. wordOf / lineOf = ConditionsTabWord / ConditionsTabLine (the conditions' own
-- words; nil when war-weariness is not kept). No level is drawn: the store's numbers are its own.
local GRAVE = { ["at breaking point"] = "bad", ["near breaking"] = "bad", ["exhausted by war"] = "warn", ["war-weary"] = "warn" }
function A.InfBoardWeary(strat, wordOf, lineOf, nameOf, max, on)
    if on == false then return nil end
    max = tonumber(max) or A.INFB.MAX_ROWS
    local out = {}
    for fac in pairs(type(strat) == "table" and strat or {}) do
        local ws = warsOf(strat, fac)
        if #ws > 0 then
            local foes, longest = {}, 0
            for _, w in ipairs(ws) do
                if type(w) == "table" then
                    foes[#foes + 1] = nm(nameOf, w.enemy) or s(w.enemy)
                    longest = math.max(longest, tonumber(w.hours) or 0)
                end
            end
            local word = (wordOf and wordOf(fac)) or "at war"
            local line = lineOf and lineOf(fac) or nil
            out[#out + 1] = { fac = fac, who = nm(nameOf, fac) or fac, hours = longest, word = word, col = GRAVE[word] or "accent",
                              why = "at war with " .. table.concat(foes, ", ") .. ((longest > 0) and (" - " .. math.floor(longest + 0.5) .. " h") or "")
                                  .. ((line and line ~= "") and (". " .. line) or "") }
        end
    end
    table.sort(out, function(a, b) if a.hours ~= b.hours then return a.hours > b.hours end return a.fac < b.fac end)
    while #out > max do table.remove(out) end
    return out
end

-- CLAUDE WAR-LEDGER-1 UI (924): THE LEDGER under WAR-WEARINESS - what each side of a war you know of has lost, from
-- A.WarLedgers() (Gemini's ledger; fog of war is inside the getter). nil list = the ledger is not kept (councils OFF) -> nil.
-- Returns { {text, tone} } for wars with any recorded loss, heaviest first, then a count of quiet ones.
local function lossWords(side)
    side = type(side) == "table" and side or {}
    local parts = {}
    local function add(n, one, many) n = tonumber(n) or 0; if n > 0 then parts[#parts + 1] = n .. " " .. ((n == 1) and one or many) end end
    add(side.mil, "warship", "warships"); add(side.civ, "civilian ship", "civilian ships"); add(side.stations, "station", "stations")
    return (#parts > 0) and table.concat(parts, ", ") or "nothing", tonumber(side.score) or 0
end
function A.InfWarLedgerLines(list, nameOf, max)
    if type(list) ~= "table" then return nil end
    max = tonumber(max) or 6
    local hit, quiet = {}, 0
    for _, w in ipairs(list) do
        if type(w) == "table" then
            local la, sa = lossWords(w.a)
            local lb, sb = lossWords(w.b)
            if sa + sb > 0 then
                hit[#hit + 1] = { total = sa + sb, sa = sa, sb = sb,
                    text = "  " .. (nm(nameOf, w.facA) or s(w.facA)) .. " lost " .. la .. "; "
                        .. (nm(nameOf, w.facB) or s(w.facB)) .. " lost " .. lb .. "." }
            else
                quiet = quiet + 1
            end
        end
    end
    table.sort(hit, function(x, y) if x.total ~= y.total then return x.total > y.total end return x.text < y.text end)
    local out = {}
    for i = 1, math.min(#hit, max) do
        local r = hit[i]
        out[#out + 1] = { text = r.text, tone = (math.abs(r.sa - r.sb) >= math.max(r.sa, r.sb) * 0.5) and "warn" or "label" }
    end
    if #hit > max then out[#out + 1] = { text = "  and " .. (#hit - max) .. " more wars with losses.", tone = "label" } end
    if quiet > 0 then
        out[#out + 1] = { text = (#hit == 0) and ("  No losses recorded yet in the " .. quiet .. ((quiet == 1) and " war" or " wars") .. " you know of.")
            or ("  " .. quiet .. ((quiet == 1) and " other war has" or " other wars have") .. " no losses recorded yet."), tone = "label" }
    end
    if #out == 0 then return nil end   -- the getter returns {} both with no war and with the ledger off: draw nothing, claim nothing
    return out
end

if DebugError then DebugError("[AICHAT][INFB] aic_influence_board.lua loaded") end
