-- aic_influence.lua - #847 (GH #65) THE INFLUENCE TAB, WIRED TO THE COUNCILS.
--
-- Ken 2026-10-26: "the influence tab has zero entries, none of the pressure/influence engine is being tracked or working".
-- The councils were working (live: 140 PRESSURE, 8 COUNCIL, 3 APPLIED lines in one session); the tab was the SPEC-420
-- placeholder and read nothing. This file keeps the councils' BOOK - every sitting: why they sat, the moves they were
-- offered, the one they chose in their own words, and what then became of it (carried out, refused, carried by an envoy
-- who arrived or never did) - and draws the three columns from that book and the live pressure.
-- The book rides its OWN card (aic_strat_book), so a failure there can only lose the book, never the councils' state.
-- Its own file: aic_hub.lua and aic_strategy.lua are both large.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][INFLUENCE] " .. tostring(msg)) end
end

local function parse(params)
    local t = {}
    for k, v in string.gmatch(tostring(params or ""), "([^|=]+)=([^|]*)") do t[k] = v end
    return t
end

A.INFLUENCE = { BOOK_MAX = 24, OFFERED_SHOWN = 8, WHY_SHOWN = 3, ROWS_SHOWN = 12 }

local function fname(id)
    if id == nil or id == "" or id == "none" then return nil end
    if id == "player" then return "you" end
    return (A.FactionName and A.FactionName(id)) or tostring(id)
end

-- pure: the councils' reasons are built from faction ids ("the war with split has lasted 46 h"); on screen they read as names.
-- #849b only where a faction is NAMED - after with/ally/by/against/from/to/on - and whole words only (%f frontiers): live, a
-- bare pass turned the move "break alliance with antigone" into "break Alliance of the Word with Antigone Republic", and
-- "split" must never touch "freesplit". A statement the council code cut off mid-sentence is closed with an ellipsis.
local IDS = { "argon", "antigone", "alliance", "hatikvah", "teladi", "ministry", "paranid", "holyorder", "split", "freesplit",
              "fallensplit", "boron", "terran", "pioneers", "scaleplate", "buccaneers", "court", "yaki", "kaori", "loanshark",
              "trinity", "scavenger", "xenon", "khaak" }
local PREP = { "with", "ally", "by", "against", "from", "to", "on" }
function A.InfluenceNames(text)
    local s = tostring(text or "")
    s = s:gsub("the player", "you")
    for _, id in ipairs(IDS) do
        local n = fname(id)
        if n and n ~= id then
            local rep = (n:gsub("%%", "%%%%"))
            for _, pr in ipairs(PREP) do s = s:gsub("%f[%w]" .. pr .. " " .. id .. "%f[%W]", pr .. " " .. rep) end
            s = s:gsub("^" .. id .. "%f[%W]", rep)   -- a reason that opens with the faction ("argon - seek peace: ...")
        end
    end
    s = s:gsub("(%as)'s (answer)", "%1' %2"):gsub("(%as)'s (peace)", "%1' %2")   -- live 236: records already in the book
    local _, q = s:gsub('"', "")
    if q % 2 == 1 then s = s:gsub("%s+$", "") .. '..."' end
    return s
end

-- pure: a move as words ("seek_peace" + "split" -> "seek peace with Zyarth Patriarchy")
local WITH = { seek_peace = "with", accept_peace = "with", refuse_peace = "from", offer_alliance = "to", accept_alliance = "with",
               break_alliance = "with", declare_war = "on", ultimatum = "to", denounce = "", demand_reparations = "from",
               surrender = "to", reinforce_front = "against", offer_protection = "to" }
local PHRASE = { accept_protection = "accept the protection of", refuse_protection = "refuse the protection of",
                 renounce_protection = "renounce the protection of" }
local YOU = { demand_stop_gifts = "demand you stop courting their people", demand_stop_stories = "demand you stop your officers' stories",
              summon_commander = "summon you to answer in person",   -- POPULARITY S3
              accept_protection = "accept your protection", refuse_protection = "refuse your protection",
              renounce_protection = "renounce your protection", offer_protection = "offer you protection" }
function A.InfluenceMove(kind, target, sector)
    local tn = fname(target)
    local s
    if target == "player" and YOU[tostring(kind)] then
        s = YOU[tostring(kind)]
    elseif PHRASE[tostring(kind)] then
        s = PHRASE[tostring(kind)] .. (tn and (" " .. tn) or "")
    else
        s = tostring(kind or "?"):gsub("_", " ")
        if tn then
            local w = WITH[tostring(kind)]
            s = s .. ((w and w ~= "") and (" " .. w .. " ") or " ") .. tn
        end
    end
    if sector and sector ~= "" then s = s .. " in " .. tostring(sector) end
    return s
end

-- #902 review E13: a protection move AssocApply SET ASIDE (Galactic politics OFF - switched off during the council's model call, or before
-- an envoy arrived) read "sworn" here. AssocApply marks it (InfluenceSetAside, below) and the outcome says what really happened.
local ASIDE = "set aside - galactic politics is off, no oath was sworn or broken"
A._assocAside = A._assocAside or {}
local function asideKey(fac, kind, target) return tostring(fac) .. "|" .. tostring(kind) .. "|" .. tostring(target) end
-- what a protection move came to the moment it was decided (aic_assoc.lua AssocApply acts on it there and then)
local function protectionOut(kind, target, fac)
    local k = asideKey(fac, kind, target)
    if fac ~= nil and A._assocAside[k] then
        local at = A._assocAside[k]
        A._assocAside[k] = nil
        if ((GetCurTime and GetCurTime()) or 0) - (tonumber(at) or 0) < 300 then return ASIDE end
    end
    if kind == "offer_protection" then
        return (target == "player") and "offered to you - your answer is awaited" or ("offered to the council of " .. (fname(target) or "?"))
    elseif kind == "accept_protection" then return "sworn"
    elseif kind == "refuse_protection" then return "refused"
    elseif kind == "renounce_protection" then return "the oath renounced" end
    return nil
end

-- #902 R7 NOTHING DELETED SILENTLY (Ken's #880 memory rule, by analogy): the book keeps BOOK_MAX sittings, and a sitting that
-- leaves it is named in the log with its gist - live, 17 sittings left past 24 with no line at all.
function A.InfluenceGist(e)
    if type(e) ~= "table" then return "?" end
    return tostring(e.ref) .. " " .. tostring(e.fac) .. " at " .. math.floor(tonumber(e.t) or 0) .. ": "
        .. (e.held and "held, no decision" or (tostring(e.kind) .. ((e.target and e.target ~= "") and (" " .. tostring(e.target)) or "")))
        .. " - " .. tostring(e.out or "still open")
end
-- trim the oldest sittings past max; each one is logged as it goes. -> the sittings that left
function A.InfluenceTrim(book, max, why)
    local gone = {}
    max = tonumber(max) or A.INFLUENCE.BOOK_MAX
    while type(book) == "table" and #book > max do
        local e = table.remove(book, 1)
        gone[#gone + 1] = e
        log("book full: " .. A.InfluenceGist(e) .. " leaves the book (" .. tostring(why or "a new sitting") .. "; the newest " .. max .. " are kept)")
    end
    return gone
end
-- pure: append one sitting to the book (newest last, capped). d = the validated decision, or nil when the council HELD.
-- extra.envoy = the move travels by envoy (its fate lands later). A move whose result the world reports back (strat_applied,
-- strat_reinforced) is left open (out = nil) until that report lands on it.
function A.InfluenceRecord(st, fac, reasons, legal, d, now, extra)
    st.book = st.book or {}
    st.bookSeq = (tonumber(st.bookSeq) or 0) + 1
    extra = extra or {}
    local offered = {}
    for _, x in ipairs(legal or {}) do
        if x.kind ~= "spread_rumour" then offered[#offered + 1] = A.InfluenceMove(x.kind, x.target, nil) end   -- W1c: covert moves are never public
    end
    local why = {}
    for _, r in ipairs(reasons or {}) do why[#why + 1] = tostring(r):sub(1, 160) end
    local e = { ref = "C-" .. st.bookSeq, fac = fac, t = now, why = why, offered = offered }
    if d then
        e.kind, e.target, e.posture = d.kind, d.target, d.posture
        -- live #1108b460: a hard cut ended the council's words mid-word ("... but through s"); a long text ends on a whole word
        local function whole(v, n)
            v = tostring(v or "")
            if #v <= n then return v end
            return (v:sub(1, n - 3):gsub("%s+%S*$", "")) .. "..."
        end
        e.assess = whole(d.assessment, 300)
        e.said = whole(d.statement, (tonumber(A.COUNCIL_VOICE) ~= 0) and 700 or 200)   -- 542 E2: a proclamation is kept whole
        if extra.envoy then e.envoy = "an envoy is on the way" end
        if d.kind == "hold" then e.out = "held - no move made"
            -- 542 E3: a hold is a story - who argued for acting and why they lost, in the council's own words
            if d.dissent and tonumber(A.COUNCIL_VOICE) ~= 0 then e.dissent = whole(d.dissent, 240); e.out = "held - " .. e.dissent end
        -- #890 refused before it went anywhere (aic_econ.lua EconCheck): closed now - no world answer will ever land on it
        elseif extra.bad and extra.bad ~= "" then e.out, e.refused = "could not be carried out - " .. tostring(extra.bad), true
        elseif tostring(d.kind):find("_protection$") and not extra.envoy then e.out = protectionOut(d.kind, d.target, fac)
        else e.out = nil end   -- open: strat_applied / strat_reinforced / the envoy's arrival lands on it
        if A.DemandIsMove and A.DemandIsMove(d.kind) then e.out = "sent to you" end   -- POPULARITY S3: the demand is the act
        if A.PeaceTermsIsMove and A.PeaceTermsIsMove(d) and not e.refused then   -- CLAUDE PEACE-1 s2: terms, not peace - the war goes on
            e.out = "peace on payment of " .. ((A.FormatCredits and A.FormatCredits(d.amount)) or tostring(d.amount)) .. " in reparations - awaiting your payment"
        end
        if d.kind == "spread_rumour" then   -- W1c: what the public sees of a covert choice - a sitting, nothing announced
            e.kind, e.target, e.said, e.covert = "hold", "none", "", true
            e.out = "the council met behind closed doors - nothing was announced"
        end
    else
        e.held = true
        e.out = "the council broke up without a decision"
    end
    st.book[#st.book + 1] = e
    A.InfluenceTrim(st.book, A.INFLUENCE.BOOK_MAX, "a new sitting")   -- #902 R7 each sitting that leaves is logged
    return e
end

-- pure: the newest OPEN sitting of that faction for that move
local function openSitting(st, fac, kind, target)
    for i = #(st.book or {}), 1, -1 do
        local e = st.book[i]
        if e.fac == fac and e.kind == kind and tostring(e.target) == tostring(target) and e.out == nil then return e end
    end
    return nil
end

-- UI-05 (#98, audit INF-01): "carried out" read as peace made when a peace OFFER was only posted. Each kind says what it did.
-- An offer or a demand stands until its target answers or it lapses (A.InfluenceLapsed).
local OFFER_KINDS = { seek_peace = "peace offered", demand_reparations = "reparations demanded", offer_alliance = "alliance offered",
                      ultimatum = "ultimatum issued" }
A.INFLUENCE_OFFER_KINDS = OFFER_KINDS
-- pure (live 236): "Free Families' answer", "Zyarth Patriarchy's answer" - a name ending in s takes the apostrophe alone
function A.InfluencePossessive(name) name = tostring(name or "them"); return name .. (name:match("[sS]$") and "'" or "'s") end
function A.InfluenceOutcome(kind, target, old, new)
    local who = (target and target ~= "" and fname(target)) or "them"
    local whose = A.InfluencePossessive(who)
    local o, n = tonumber(old), tonumber(new)
    local rel = (o and n and n < o) and " - relations worsened" or ((o and n and n > o) and " - relations improved" or "")
    if OFFER_KINDS[kind] then return OFFER_KINDS[kind] .. " - awaiting " .. whose .. " answer" end
    if kind == "declare_war" then return "war declared on " .. who end
    if kind == "accept_peace" then return "peace made with " .. who end
    if kind == "surrender" then return "surrendered to " .. who .. " - the war is over" end
    if kind == "refuse_peace" then return "refused " .. whose .. " peace" .. rel end
    if kind == "accept_alliance" then return "alliance made with " .. who end
    if kind == "break_alliance" then return "alliance with " .. who .. " broken" .. rel end
    if kind == "denounce" then return "denounced " .. who .. rel end
    return "carried out" .. rel
end
-- pure: the world's answer (md Strat_apply -> strat_applied) lands on its sitting, in words
function A.InfluenceApplied(st, q)
    local e = openSitting(st, q.fac, q.kind, q.target)
    if not e then return nil end
    if q.bad and q.bad ~= "" then
        e.out, e.refused = "could not be carried out - " .. tostring(q.bad), true
    else
        e.out = A.InfluenceOutcome(q.kind, q.target, q.old, q.new)
        if OFFER_KINDS[q.kind] then e.offerOpen = true end
    end
    return e
end
-- UI-05 (#98, audit INF-02): an answer lands on the sitting that made the offer. `fac` answered `offerer`'s offer with `kind`
-- (accept_peace / refuse_peace / accept_alliance / surrender). -> the offer's row, now closed
function A.InfluenceAnswered(st, fac, kind, offerer, answerRef)
    if type(st) ~= "table" or type(st.book) ~= "table" then return nil end
    local wants = (kind == "accept_alliance") and { offer_alliance = true } or { seek_peace = true, demand_reparations = true }
    for i = #st.book, 1, -1 do
        local e = st.book[i]
        if e.fac == offerer and tostring(e.target) == tostring(fac) and wants[e.kind] and e.offerOpen then
            e.offerOpen = nil
            local how = (kind == "refuse_peace") and "refused by " or "accepted by "
            e.out = OFFER_KINDS[e.kind] .. " - " .. how .. (fname(fac) or "them") .. (answerRef and (" at " .. answerRef) or "")
                .. ((kind == "accept_peace" or kind == "surrender") and " - the war is over" or "")
            e.answeredBy = answerRef
            return e
        end
    end
    return nil
end
-- pure (draw time): an offer nobody answered within the answer window has LAPSED - said so, never left "awaiting" forever
function A.InfluenceLapsed(e, now, ttl)
    if type(e) ~= "table" or not e.offerOpen or not e.t then return false end
    return (tonumber(now) or 0) - (tonumber(e.t) or 0) > (tonumber(ttl) or (24 * 3600))
end

-- pure: a front reinforced (md Strat_reinforce -> strat_reinforced) lands on its sitting
function A.InfluenceReinforced(st, q)
    local e = openSitting(st, q.fac, "reinforce_front", q.target)
    if not e then return nil end
    if q.bad and q.bad ~= "" then
        e.out, e.refused = "could not be carried out - " .. tostring(q.bad), true
    else
        local n = (tonumber(q.reb) or 0) + (tonumber(q.bor) or 0)
        e.out = n .. " warship" .. (n == 1 and "" or "s") .. " sent to the front" .. ((q.sec and q.sec ~= "") and (" in " .. q.sec) or "")
    end
    return e
end

-- pure: an envoy's fate (aic_envoy.lua strat_envoy; id = fac_target_kind_time) lands on the sitting that sent him
function A.InfluenceEnvoy(st, p)
    local id = tostring(p.id or "")
    for i = #(st.book or {}), 1, -1 do
        local e = st.book[i]
        local pre = tostring(e.fac) .. "_" .. tostring(e.target) .. "_" .. tostring(e.kind) .. "_"
        if e.envoy and not e.envoyDone and id:sub(1, #pre) == pre then
            if p.kind == "sent" then
                e.envoy = "carried by " .. tostring(p.ship or "an envoy")
            elseif p.kind == "delivered" or p.kind == "overlap" then
                e.envoy, e.envoyDone = "the word was delivered", true
                -- #850 a protection offer stands from the moment it arrives (the other moves wait for strat_applied)
                if e.out == nil and tostring(e.kind):find("_protection$") then e.out = protectionOut(e.kind, e.target, e.fac) end
            else
                e.envoy, e.envoyDone = "the envoy never arrived" .. ((p.why and p.why ~= "") and (" - " .. p.why) or ""), true
                -- #850 the terms rode with him: a move whose word never arrived never took effect
                if e.out == nil then e.out = "never took effect - the word never reached them" end
            end
            return e
        end
    end
    return nil
end

-- pure: the pressure on each faction, heaviest first. Only factions with something pressing (>= 1).
function A.InfluencePressures(st, strat, thresh, now)
    local out = {}
    -- UI-05 (INF-04 follow-up): only a realm that SITS has a council to press - a realm with no census picture (no council:
    -- Yaki, Fallen Families) is left off PRESSURES once any census has come in; a reading is shown on the 0-100 scale
    local anySeat = type(strat) == "table" and next(strat) ~= nil
    for fac, p in pairs((st and st.pressure) or {}) do
        p = math.min(100, tonumber(p) or 0)
        if p >= 1 and ((not anySeat) or strat[fac] ~= nil) then
            local last = st.last and tonumber(st.last[fac])
            local g = st.griev and st.griev[fac] and st.griev[fac][1]
            out[#out + 1] = { fac = fac, name = (strat and strat[fac] and strat[fac].name) or fname(fac) or fac, p = math.floor(p),
                              over = p >= thresh, why = (st.why and st.why[fac]) or {}, ago = last and math.max(0, now - last) or nil,
                              griev = g and g.text or nil, queued = st.queue and st.queue[fac] or false }
        end
    end
    table.sort(out, function(a, b) if a.p ~= b.p then return a.p > b.p end return tostring(a.fac) < tostring(b.fac) end)
    return out
end

-- pure: a reason repeated census after census ("... has lasted 46 h", "... 47 h") is ONE reason, in its newest wording;
-- the newest n distinct reasons, oldest first
function A.InfluenceWhy(list, n)
    local out, seen = {}, {}
    for i = #(list or {}), 1, -1 do
        local k = tostring(list[i]):gsub("%d+", "#")
        if not seen[k] then seen[k] = true; table.insert(out, 1, list[i]) end
        if #out >= n then break end
    end
    return out
end

-- pure: "59 min ago" / "3 h ago"
function A.InfluenceAgo(s)
    s = tonumber(s)
    if not s then return nil end
    if s < 90 then return "just now" end
    if s < 5400 then return math.floor(s / 60 + 0.5) .. " min ago" end
    return math.floor(s / 3600 + 0.5) .. " h ago"
end

-- ---------------------------------------------------------------- the book's own card
local TOKEN = "aic_strat_book"
A._infBook = A._infBook or { book = {}, bookSeq = 0 }
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.book, c.bookSeq = 1, A._infBook.book, A._infBook.bookSeq
    A.StoreCard(TOKEN, c)
end
A.InfluenceSave = save
function A.InfluenceHydrate()
    if A._infHydrated or not A.LoadCard then return end
    A._infHydrated = true
    A.LoadCard(TOKEN, function(card)
        -- MERGE, never replace (#781): sittings recorded before the read landed follow the stored ones, renumbered, and a
        -- sitting already in the stored book (same faction, same time, same move) is not added twice
        if type(card) == "table" and type(card.book) == "table" then
            local mine, seen = A._infBook.book or {}, {}
            local merged = {}
            for _, e in ipairs(card.book) do merged[#merged + 1] = e; seen[tostring(e.fac) .. "|" .. tostring(e.t) .. "|" .. tostring(e.kind)] = true end
            local seq = tonumber(card.bookSeq) or #merged
            for _, e in ipairs(mine) do
                if not seen[tostring(e.fac) .. "|" .. tostring(e.t) .. "|" .. tostring(e.kind)] then
                    seq = seq + 1; e.ref = "C-" .. seq; merged[#merged + 1] = e
                end
            end
            A.InfluenceTrim(merged, A.INFLUENCE.BOOK_MAX, "merged with the stored book")   -- #902 R7 logged, never silent
            A._infBook.book, A._infBook.bookSeq = merged, seq
        end
        log("councils' book restored: " .. #(A._infBook.book or {}) .. " sitting(s)")
    end)
end

-- the live entry point (aic_strategy.lua council()): record the sitting, keep the card
function A.InfluenceSitting(fac, reasons, legal, d, now, extra)
    local e = A.InfluenceRecord(A._infBook, fac, reasons, legal, d, now, extra)
    log("INFLUENCE " .. e.ref .. " " .. tostring(fac) .. ": " .. (e.held and "held" or tostring(e.kind)) .. " - " .. tostring(e.out or "open"))
    -- REP-PETITION (aic_petitions.lua): a petition this council read is answered from what it publicly did at this sitting
    if A.PetitionSitting then pcall(A.PetitionSitting, fac, e, legal, now) end
    -- UI-05 (#98, audit INF-02): an answer closes the offer it answers, and each row names the other
    if d and (d.kind == "accept_peace" or d.kind == "refuse_peace" or d.kind == "accept_alliance") and not (extra and extra.bad and extra.bad ~= "") then
        local o = A.InfluenceAnswered(A._infBook, fac, d.kind, d.target, e.ref)
        if o then
            e.answers = o.ref
            log("INFLUENCE " .. o.ref .. " " .. tostring(o.fac) .. " " .. tostring(o.kind) .. ": " .. tostring(o.out))
        end
    end
    pcall(save)
    return e
end

-- #902 review E13: aic_assoc.lua AssocApply set a protection move aside. At a council the sitting is recorded just after (the mark is
-- read by protectionOut); by envoy, the sitting that sent him either still waits for his word (the mark is read when it lands) or
-- already shows the outcome (rewritten now). -> the sitting rewritten, or nil
function A.InfluenceSetAside(fac, kind, target, byEnvoy)
    A._assocAside[asideKey(fac, kind, target)] = (GetCurTime and GetCurTime()) or 0
    if not byEnvoy then return nil end
    for i = #(A._infBook.book or {}), 1, -1 do
        local e = A._infBook.book[i]
        if e.envoy and e.fac == fac and e.kind == kind and tostring(e.target) == tostring(target) then
            if e.out == nil or e.refused or e.out == ASIDE then return nil end
            e.out = ASIDE
            A._assocAside[asideKey(fac, kind, target)] = nil
            log("INFLUENCE " .. tostring(e.ref) .. " " .. tostring(fac) .. ": " .. tostring(kind) .. " - " .. ASIDE)
            pcall(save)
            return e
        end
    end
    return nil
end

-- ---------------------------------------------------------------- THE TAB
-- H carries the hub's own drawing helpers so this screen looks like the rest of the hub.
function A.InfluenceDraw(frame, x, y, w, h, H)
    local TOK, ascii = H.TOK, H.ascii
    local st = A._stratSt or {}
    local now = (GetCurTime and GetCurTime()) or 0
    local thresh = (A.STRAT_CFG and A.STRAT_CFG.thresh) or 50
    local gap = Helper.scaleX(20)
    local colW = math.floor((w - 2 * gap) / 3)
    local cx = { x, x + colW + gap, x + 2 * (colW + gap) }
    local fy = y + h - Helper.scaleY(96)
    -- over a live comm, vanilla draws the NPC portrait bottom-right (top edge ~0.62 of the screen, #687c): the third column
    -- and its footer end above it
    local fyc = { fy, fy, fy }
    local hubm = rawget(_G, "AIC_Hub_Menu")
    if hubm and hubm.overComm then fyc[3] = math.min(fy, math.floor((Helper.viewHeight or 1080) * 0.62) - Helper.scaleY(48)) end
    local function column(i, title, sub)
        local yy = H.sectionHeader(frame, cx[i], y, colW, title)
        yy = H.note(frame, cx[i], yy, colW, sub, TOK.npc)
        -- X4 scrolls a table only through selectable rows (#687b): rows are selectable, highlight off
        return frame:addTable(1, { tabOrder = H.nextTab(), x = cx[i], y = yy, width = colW, highlightMode = "off",
                                   maxVisibleHeight = math.max(H.rowH(3), fyc[i] - yy - Helper.scaleY(8)),
                                   backgroundID = "solid", backgroundColor = TOK.panel })
    end
    -- reason = text built from faction ids by the councils' code (names it); everything else is already in words
    local function line(t, text, color, indent, reason)
        local r = t:addRow(true, {})
        r[1]:createText((indent and "   " or "") .. ascii(reason and A.InfluenceNames(text) or tostring(text)), { color = color or TOK.label, wordwrap = true })
    end
    local function head(t, text, color)
        local r = t:addRow(true, { bgColor = TOK.btn })
        r[1]:createText(ascii(text), { color = color or TOK.value })
    end
    -- Ken 2026-10-27: "these pressures and options need to be drop downs so they don't clutter the screen". Each realm and each
    -- sitting is one [+]/[-] row (the DOCTRINE ranks pattern, #674); its lines show only when it is opened. All start closed.
    A._infOpen = A._infOpen or { p = {}, o = {} }
    local OPEN = A._infOpen
    local function refresh() if hubm and hubm.refresh then hubm.refresh() end end
    local function fold(t, set, key, text, color)
        local open = set[key] == true
        local r = t:addRow(true, {})
        r[1]:createButton({ active = true, bgColor = open and TOK.sel or TOK.btn })
            :setText((open and "[-]  " or "[+]  ") .. ascii(text), { halign = "left", color = color or TOK.value })
        r[1].handlers.onClick = function() set[key] = (not open) or nil; refresh() end
        return open
    end
    local function allRow(t, set, keys)
        local any = false
        for _, k in ipairs(keys) do if set[k] then any = true end end
        local r = t:addRow(true, {})
        r[1]:createButton({ active = #keys > 0, bgColor = TOK.btn }):setText(any and "Close all" or "Open all", { halign = "center", color = TOK.label })
        r[1].handlers.onClick = function() for _, k in ipairs(keys) do set[k] = (not any) or nil end; refresh() end
    end

    -- PRESSURES
    local t1 = column(1, "pressures", "What is pressing on each faction - losses, shortfalls, contested ground.")
    local ps = A.InfluencePressures(st, A._strat, thresh, now)
    if #ps == 0 then
        line(t1, (next(A._strat or {}) == nil) and "Nothing on record yet - the realms have not taken stock of themselves yet."
            or "Nothing presses on any realm right now.", TOK.dim)
    end
    local pkeys = {}
    for i = 1, math.min(#ps, A.INFLUENCE.ROWS_SHOWN) do pkeys[i] = "p|" .. tostring(ps[i].fac or ps[i].name) end
    if #pkeys > 0 then allRow(t1, OPEN.p, pkeys) end
    for i = 1, math.min(#ps, A.INFLUENCE.ROWS_SHOWN) do
        local e = ps[i]
        local cw = A.ConditionsTabWord and A.ConditionsTabWord(e.fac) or nil   -- #904 the realm's war-weariness, in words
        if fold(t1, OPEN.p, pkeys[i], e.name .. "  " .. e.p .. " / " .. thresh .. (e.queued and "  - council called" or (e.over and "  - over the line" or "")) .. (cw and ("  - " .. cw) or ""),
                e.over and TOK.bad or TOK.value) then
            local cl = A.ConditionsTabLine and A.ConditionsTabLine(e.fac) or nil
            if cl then line(t1, cl, TOK.label, true, true) end
            local why = A.InfluenceWhy(e.why, A.INFLUENCE.WHY_SHOWN)
            for _, r in ipairs(why) do line(t1, r, TOK.label, true, true) end
            if #why == 0 and e.griev then line(t1, e.griev, TOK.label, true, true) end
            line(t1, e.ago and ("Last sat in council " .. A.InfluenceAgo(e.ago) .. ".") or "Has not sat in council on record.", TOK.dim, true)
        end
    end
    if #ps > A.INFLUENCE.ROWS_SHOWN then line(t1, (#ps - A.INFLUENCE.ROWS_SHOWN) .. " more realm(s) under lighter pressure.", TOK.dim) end
    if H.keep then H.keep("influence|pressures", t1) end   -- #848 a redraw keeps each column where the player had it

    -- OPTIONS WEIGHED (newest first)
    local book = (A._infBook and A._infBook.book) or {}
    local t2 = column(2, "options weighed", "The options a faction weighed, and the one they settled on.")
    if #book == 0 then line(t2, "Nothing on record yet - no council has sat since this record began.", TOK.dim) end
    local okeys = {}
    for i = #book, math.max(1, #book - A.INFLUENCE.ROWS_SHOWN + 1), -1 do okeys[#okeys + 1] = "o|" .. tostring(book[i].ref) end
    if #okeys > 0 then allRow(t2, OPEN.o, okeys) end
    for i = #book, math.max(1, #book - A.INFLUENCE.ROWS_SHOWN + 1), -1 do
        local e = book[i]
        -- closed, the row still says what they settled on
        local chose = e.held and "no decision" or ("chose " .. A.InfluenceMove(e.kind, e.target))
        if fold(t2, OPEN.o, "o|" .. tostring(e.ref), e.ref .. "  " .. (fname(e.fac) or "?") .. " - " .. chose .. (e.t and ("  - " .. A.InfluenceAgo(now - e.t)) or ""),
                e.held and TOK.npc or TOK.value) then
            if e.why and #e.why > 0 then
                local ws = {}
                for _, r in ipairs(A.InfluenceWhy(e.why, 4)) do ws[#ws + 1] = A.InfluenceNames(r) end
                line(t2, "Why they sat: " .. table.concat(ws, "; "), TOK.dim, true)
            end
            local shown = {}
            for k = 1, math.min(#(e.offered or {}), A.INFLUENCE.OFFERED_SHOWN) do shown[#shown + 1] = e.offered[k] end
            line(t2, "Weighed " .. #(e.offered or {}) .. ": " .. table.concat(shown, ", ")
                .. ((#(e.offered or {}) > #shown) and (", and " .. (#e.offered - #shown) .. " more") or ""), TOK.label, true)
            if e.held then line(t2, "No decision - " .. tostring(e.out), TOK.npc, true)
            else
                line(t2, "Chose: " .. A.InfluenceMove(e.kind, e.target) .. ((e.posture and e.posture ~= "") and (" (posture: " .. e.posture .. ")") or ""), TOK.good, true)
                if e.said and e.said ~= "" then line(t2, "\"" .. e.said .. "\"", TOK.value, true) end
            end
        end
    end
    if H.keep then H.keep("influence|options", t2) end

    -- ACTIONS TAKEN (newest first)
    local t3 = column(3, "actions taken", "What was actually carried out, held back, or refused - each with its reference.")
    local n3 = 0
    for i = #book, 1, -1 do
        local e = book[i]
        if n3 >= A.INFLUENCE.ROWS_SHOWN then break end
        n3 = n3 + 1
        local what = e.held and "no decision" or A.InfluenceMove(e.kind, e.target)
        head(t3, e.ref .. "  " .. (fname(e.fac) or "?") .. ": " .. what, e.refused and TOK.bad or (e.held and TOK.npc or TOK.value))
        -- UI-05 (#98, audit INF-02): an offer nobody answered in time reads LAPSED, never "awaiting" forever
        local out = e.out
        if A.InfluenceLapsed(e, now, A.STRAT_OFFER_TTL) then
            out = (OFFER_KINDS[e.kind] or "offer made") .. " - lapsed: " .. (fname(e.target) or "they") .. " never answered"
        end
        line(t3, out or "orders sent - no word back yet", e.refused and TOK.bad or ((out == nil) and TOK.npc or TOK.label), true)
        -- UI-05 (#98, audit INF-03, law 6): WHY they acted and what they SAID, on the row itself - not only one fold away
        -- UI-19 fog of war: the council's private assessment (for a declared bluff, the truth) is never shown - the player has no
        -- agent inside any council; why they SAT (the pressures, public) stands in its place
        if not e.held and e.why and e.why[1] then
            line(t3, "Why they sat: " .. A.InfluenceNames(tostring(A.InfluenceWhy(e.why, 1)[1] or e.why[1]):sub(1, 220)), TOK.dim, true)
        end
        if not e.held and e.said and e.said ~= "" and e.kind ~= "hold" then line(t3, "\"" .. e.said .. "\"", TOK.value, true) end
        if e.answers then line(t3, "Answering " .. tostring(e.answers), TOK.dim, true) end
        if e.envoy then line(t3, "Envoy: " .. tostring(e.envoy), TOK.dim, true) end
    end
    if n3 == 0 then line(t3, "Nothing on record yet - nothing has been actioned since this record began.", TOK.dim) end
    if H.keep then H.keep("influence|actions", t3) end

    -- the design's pinned footers: the rules this screen makes visible
    H.note(frame, cx[1], fy, colW, "COMPOSITE", TOK.label)
    H.note(frame, cx[1], fy + Helper.scaleY(20), colW, "Below the line they sit on their hands - unless the dice say otherwise.", TOK.dim)
    H.note(frame, cx[2], fy, colW, "WHEN THE READ IS UNCLEAR", TOK.label)
    H.note(frame, cx[2], fy + Helper.scaleY(20), colW, "They wait. Nobody acts on a guess.", TOK.npc)
    H.note(frame, cx[3], fyc[3], colW, "THE RECORD", TOK.label)
    H.note(frame, cx[3], fyc[3] + Helper.scaleY(20), colW, "Every deal carries a reference. The same one never gets paid twice.", TOK.dim)
end

if RegisterEvent then
    -- the world's answers land on their sittings (aic_strategy.lua / aic_envoy.lua log the same events; listeners stack)
    local function landed(e)
        if e then
            log("INFLUENCE " .. e.ref .. " " .. tostring(e.fac) .. " " .. tostring(e.kind) .. ": " .. tostring(e.out) .. (e.envoy and (" | envoy: " .. e.envoy) or ""))
            -- NEWSPOP S1 (aic_proclaim.lua): a public move that landed is proclaimed by its ruler, once (the mark rides this card)
            if A.ProclaimLanded then pcall(A.ProclaimLanded, e) end
            pcall(save)
        end
    end
    RegisterEvent("AIChat.strat_applied", function(_, params) landed(A.InfluenceApplied(A._infBook, parse(params))) end)
    RegisterEvent("AIChat.strat_reinforced", function(_, params) landed(A.InfluenceReinforced(A._infBook, parse(params))) end)
    RegisterEvent("AIChat.strat_envoy", function(_, params) landed(A.InfluenceEnvoy(A._infBook, parse(params))) end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.InfluenceHydrate) end

log("aic_influence.lua loaded")
