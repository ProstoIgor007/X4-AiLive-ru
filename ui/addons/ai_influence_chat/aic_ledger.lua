-- aic_ledger.lua - #784 THE MONEY LEDGER (Research Gate "Reason-reservation ledger - attach a cause to the engine's own
-- money delta"; acceptance: "the player can ask where the money went and get a truthful answer").
--
-- MD writes each credit AiLive moves on the player's account through Money_log: the cause, the counterparty, and the
-- ENGINE's delta (player.money read before and after the move). This keeps the last rows in the save (a guarded store -
-- never written before it is read, #781) and gives the facts to the player's own officers when his words are about money,
-- so "where did my money go?" is answered from the record, never from a guess. The prose is the officer's; the numbers
-- are the engine's. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LEDGER] " .. tostring(m)) end end

-- #893 SPEC-893 A1 (YOUR ACCOUNT): NOTHING PAST THE CAP IS DROPPED ANY MORE (it was: table.remove, silently - #880 "nothing
-- deleted silently"). KEEP rows stay on the live card (SETTINGS > ECONOMIC > YOUR ACCOUNT, e_acctKeep) and the live card is
-- also held under LIVE_BYTES by the codec's own bound (aic_cardcodec.lua CodecPreflight; the card cap is 12,000). Every older
-- row MOVES to the archive: chunk cards "aic_ledger_a<k>" of at most CHUNK_BYTES, written as the rows arrive, and the index
-- card "aic_ledger_ax" holding each sealed chunk's exact sums per cause ("k|rows|t0|t1|C:in:out:n;..."). The archive reaches
-- as far back as #880's Memory depth (DEPTH chunks); past it the oldest chunk FOLDS into one exact total per cause - logged
-- as FOLD and shown on the page. A seal folds at most one chunk, so lowering a setting never deletes anything by itself: the
-- archive stops growing (as #880's own archive does, aic_history.lua "lowering it only stops growth - never deletes").
-- Nothing moves before both reads have landed (#781), nor before the chunk cards past the index's last are read (an index
-- that is behind - unreadable, or an older journal copy - never lets a spill write over a chunk; #893 review). Rows carry `t` (game seconds, MD player.age - "Current game time",
-- scriptproperties.xml; the same clock as C.GetCurrentGameTime) since #893; older rows only `day` (really game HOURS).
A.LEDGER = { KEEP = 60, TELL = 8, LIVE_BYTES = 10000, CHUNK_BYTES = 10000, INDEX_BYTES = 10000, BAD_BYTES = 1200,
             SCAN_MAX = 10000, DEPTH = { 4, 8, 16, 32 } }
A._ledger = A._ledger or { rows = {} }
A._ledger.arc = A._ledger.arc or { ready = false, n = 1, open = {}, ch = {}, bad = {}, cache = {}, loading = {} }
local ARC = A._ledger.arc
local TOKEN, TOKEN_AX = "aic_ledger", "aic_ledger_ax"
function A.LedgerChunkToken(k) return "aic_ledger_a" .. string.format("%d", math.floor(tonumber(k) or 0)) end

-- #893 a row is KEPT in a card as one compact string "d|day|t|why|who|what|by|tag" (the MD wire's own separator, so no field
-- holds a "|"); in memory it stays a table. By the codec's bound a table row costs ~170 bytes (every number counts 32), a
-- string row ~80: 80 rows fit the live card. A card from before #893 kept tables - both are read.
local function fld(v) return (tostring(v or ""):gsub("|", "/")) end
-- Preserve observed hundredths without changing the old whole-credit format.
local function amount(n)
    n=tonumber(n) or 0
    return string.format(n%1==0 and "%.0f" or "%.2f",n)
end
local function rounded(n) return (n<0 and -1 or 1)*math.floor(math.abs(n)*100+0.5)/100 end
local function rowEnc(r)
    return amount(r.d) .. string.format("|%.0f|", tonumber(r.day) or 0) .. (tonumber(r.t) and string.format("%.0f", r.t) or "")
        .. "|" .. fld(r.why) .. "|" .. fld(r.who) .. "|" .. fld(r.what) .. "|" .. fld(r.by) .. "|" .. fld(r.tag) .. ((tonumber(r.ik) or 0)>0 and ("|"..amount(r.ik)) or "")
end
local function rowDec(s)
    if type(s) == "table" then return s end
    local p = {}
    for x in (tostring(s or "") .. "|"):gmatch("([^|]*)|") do p[#p + 1] = x end
    local d = tonumber(p[1])
    if not d then return nil end
    local r = { d = d, day = tonumber(p[2]) or 0, why = p[4] or "", who = p[5] or "" }
    if tonumber(p[3]) then r.t = tonumber(p[3]) end
    if (p[6] or "") ~= "" then r.what = p[6] end
    if (p[7] or "") ~= "" then r.by = p[7] end
    if (p[8] or "") ~= "" then r.tag = p[8] end
    if d==0 and (tonumber(p[9]) or 0)>0 then r.ik=tonumber(p[9]) end
    return r
end
A.LedgerRowEnc, A.LedgerRowDec = rowEnc, rowDec
local function encRows(rows) local out = {}; for i, r in ipairs(rows or {}) do out[i] = rowEnc(r) end; return out end
-- #893 review: the archive's list of unreadable rows holds each text ONCE (a chunk read again each session added the same
-- ones again) and stays under BAD_BYTES, outside the index's own measure; one past that is written whole in the log
local function keepBad(s, restored)
    local arc = A._ledger.arc
    if not arc then return end
    s = tostring(s)
    arc.badSeen = arc.badSeen or {}
    if arc.badSeen[s] then return end
    arc.badSeen[s] = true
    local used = 0
    for _, x in ipairs(arc.bad) do used = used + ((A.LedgerBytes and A.LedgerBytes(x)) or (#x + 2)) + 1 end
    if used + ((A.LedgerBytes and A.LedgerBytes(s)) or (#s + 2)) + 1 > A.LEDGER.BAD_BYTES then
        log("ledger row unreadable and the archive's list of them is full - not kept there; as written: " .. s)
        return
    end
    arc.bad[#arc.bad + 1] = s
    if not restored then arc.dirty = true end   -- the index is saved with it once the archive is read
end
-- rows as a card kept them -> tables; one that cannot be read is kept, as written, in the archive's list of the unreadable
local function decRows(list, into)
    into = into or {}
    for _, s in ipairs(type(list) == "table" and list or {}) do
        local r = rowDec(s)
        if r then into[#into + 1] = r
        else
            keepBad(s)
            log("ledger row unreadable - kept as written: " .. tostring(s))
        end
    end
    return into
end
-- #893 review: the live card keeps its string rows under `rs`, with `rows` left empty: a build from before #893 reads `rows`
-- as tables (credits(r.d) on a string threw, and the officer's prompt failed to build), so it now finds no rows instead
local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.rs, c.rows = 3, encRows(A._ledger.rows), {}
    A.StoreCard(TOKEN, c)
end

-- the causes the account page groups by, read from the START of the `why` string (those strings are keys: never renamed)
A.LEDGER_CAUSES = {
    { k = "contracts", c = "C", title = "Contracts", pre = { "a contract reward", "compensation for a revoked contract" } },
    { k = "tribute", c = "T", title = "Tribute and supply", pre = { "tribute from a vassal", "a vassalage payment", "supply contract premium" } },
    { k = "deals", c = "D", title = "Deals", pre = { "a warship sold", "refund: a warship", "refund: a hull", "a negotiated settlement",
                                                     "a sweetener in negotiation", "wares delivered under a deal", "loan " } },
    { k = "people", c = "P", title = "People", pre = { "signing fee for ", "a payment in conversation" } },
    { k = "orders", c = "O", title = "Your orders", pre = { "allowance", "under your orders", "bought under your", "sold under your" } },
    -- #85b (GH #85): a war's settlement - not a vassal's duty, not a contract's term (under "Tribute and supply" a beaten enemy would read
    -- as the player's vassal); with no row it fell to Other. Its own letter R: an older build reads R as Other, a sealed chunk keeps X.
    { k = "reparations", c = "R", title = "War reparations", pre = { "war reparations" } },
    { k = "fleetsvc", c = "F", title = "Fleet repairs and supplies", pre = { "fleet service: " } },
    { k = "other", c = "X", title = "Other", pre = {} },
}
local CAUSE_C = {}
for _, c in ipairs(A.LEDGER_CAUSES) do CAUSE_C[c.c] = c end
-- pure: a row's cause key; a `why` nobody listed is "other" - it is still shown, with its own words
function A.LedgerCause(why, tag)
    if tostring(tag or ""):sub(1, 6) == "allow:" then return "orders" end
    local w = tostring(why or ""):lower()
    for _, c in ipairs(A.LEDGER_CAUSES) do
        for _, p in ipairs(c.pre) do if w:sub(1, #p) == p then return c.k end end
    end
    return "other"
end
function A.LedgerCauseTitle(k)
    for _, c in ipairs(A.LEDGER_CAUSES) do if c.k == k then return c.title end end
    return "Other"
end
local function rowT(r) return tonumber(r and r.t) or ((tonumber(r and r.day) or 0) * 3600) end
A.LedgerRowT = rowT
-- pure: exact sums per cause { [k] = { i = in, o = out, n = rows } } in whole credits (a double is exact to 2^53)
local function addSums(a, b)
    for k, e in pairs(b or {}) do
        local x = a[k] or { i = 0, o = 0, n = 0 }
        a[k] = x
        x.i, x.o, x.n = x.i + (tonumber(e.i) or 0), x.o + (tonumber(e.o) or 0), x.n + (tonumber(e.n) or 0)
        if (tonumber(e.ik) or 0)>0 then x.ik=(tonumber(x.ik) or 0)+e.ik end
    end
    return a
end
A.LedgerSumsAdd = addSums
function A.LedgerSums(rows, into)
    local s = into or {}
    for _, r in ipairs(rows or {}) do
        local d = rounded(tonumber(r.d) or 0)
        local k = A.LedgerCause(r.why, r.tag)
        local e = s[k] or { i = 0, o = 0, n = 0 }
        s[k] = e
        if d > 0 then e.i = e.i + d else e.o = e.o - d end
        e.n = e.n + 1
        if d==0 and (tonumber(r.ik) or 0)>0 then e.ik=(tonumber(e.ik) or 0)+r.ik end
    end
    return s
end
function A.LedgerSumsStr(s)
    local out = {}
    for _, c in ipairs(A.LEDGER_CAUSES) do
        local e = s and s[c.k]
        if e and ((e.n or 0) > 0 or (e.i or 0) ~= 0 or (e.o or 0) ~= 0) then
            out[#out + 1] = c.c .. ":" .. amount(e.i) .. ":" .. amount(e.o) .. ":" .. string.format("%d", e.n) .. ((tonumber(e.ik) or 0)>0 and (":"..amount(e.ik)) or "")
        end
    end
    return table.concat(out, ";")
end
function A.LedgerSumsParse(str)
    local s = {}
    for rec in tostring(str or ""):gmatch("[^;]+") do
        local c,i,o,n,ik=rec:match("^(%a):([%-%.%d]+):([%-%.%d]+):(%d+):([%.%d]+)$")
        if not c then c,i,o,n=rec:match("^(%a):([%-%.%d]+):([%-%.%d]+):(%d+)$") end
        if c then
        local k = CAUSE_C[c] and CAUSE_C[c].k or "other"   -- a cause letter this build does not know still counts, as Other
        addSums(s, { [k] = { i = tonumber(i), o = tonumber(o), n = tonumber(n), ik=tonumber(ik) } })
        end
    end
    return s
end
local function entryStr(e) return string.format("%d|%d|%.0f|%.0f|", e.k, e.n, e.a, e.b) .. A.LedgerSumsStr(e.s) end
local function entryParse(str)
    local k, n, a, b, s = tostring(str or ""):match("^(%d+)|(%d+)|(%-?%d+)|(%-?%d+)|(.*)$")
    if not k then return nil end
    return { k = tonumber(k), n = tonumber(n), a = tonumber(a), b = tonumber(b), s = A.LedgerSumsParse(s) }
end
local function foldStr(f) return string.format("%d|%d|%.0f|%.0f|", f.c, f.n, f.a, f.b) .. A.LedgerSumsStr(f.s) end
local function foldParse(str)
    local e = entryParse(str)
    if not e then return nil end
    return { c = e.k, n = e.n, a = e.a, b = e.b, s = e.s }
end
-- the size a card takes by the codec's own bound (an upper bound; numbers count 32 bytes); a like bound when it is not loaded
local function estimate(v)
    local k = type(v)
    if k == "string" then
        local n = #v + 2
        for i = 1, #v do local b = v:byte(i); if b == 34 or b == 92 then n = n + 1 elseif b < 32 then n = n + 5 end end
        return n
    elseif k == "number" then return 32
    elseif k == "boolean" then return 5
    elseif k == "table" then
        local n = 2
        for key, e in pairs(v) do n = n + 1 + estimate(e) + ((type(key) == "string") and (#key + 3) or 0) end
        return n
    end
    return 4
end
local function bytes(v)
    if A.CodecPreflight then
        local ok, n = pcall(A.CodecPreflight, v, 1e12)
        if ok and tonumber(n) then return tonumber(n) end
    end
    return estimate(v)
end
A.LedgerBytes = bytes
-- how many chunks the archive holds before the oldest folds: #880 Memory depth LIGHT / STANDARD / DEEP / VAST
function A.LedgerDepthChunks()
    -- #893 review: MD pushes the saved Memory depth at every load (AIChat.toggles_config); until it has landed the depth is
    -- not known, and STANDARD's 8 folded a VAST save's rows - so until then nothing folds for depth
    if A.MEM_DEPTH == nil then return tonumber(A.LEDGER.DEPTH[#A.LEDGER.DEPTH]) or 32 end
    local d = math.max(1, math.min(4, math.floor(tonumber(A.MEM_DEPTH) or 2)))
    return tonumber(A.LEDGER.DEPTH[d]) or 8
end
-- the live rows kept on the card (e_acctKeep); until the saved settings land a trim keeps up to the setting's most
function A.LedgerKeepN()
    local k = tonumber(A.LEDGER.KEEP) or 60
    if A.TuneTrimCap then k = tonumber(A.TuneTrimCap("e_acctKeep", k)) or k end
    return math.max(1, math.floor(k))
end

local function axCard(noBad)
    local c = { n = ARC.n, on = #ARC.open, ch = {} }
    if #ARC.open > 0 then
        c.os = A.LedgerSumsStr(A.LedgerSums(ARC.open))
        c.oa, c.ob = rowT(ARC.open[1]), rowT(ARC.open[#ARC.open])
    end
    for i, e in ipairs(ARC.ch) do c.ch[i] = entryStr(e) end
    if ARC.fold then c.fold = foldStr(ARC.fold) end
    if #ARC.bad > 0 and not noBad then c.bad = ARC.bad end
    return c
end
local function saveAx()
    if not (ARC.ready and A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    for k, v in pairs(axCard()) do c[k] = v end
    c.v = 1
    A.StoreCard(TOKEN_AX, c)
end
local function saveOpen()
    if not (ARC.ready and A.StoreCard and A.NewCard) or #ARC.open == 0 then return end
    local c = A.NewCard()
    c.v, c.k, c.rows = 2, ARC.n, encRows(ARC.open)
    A.StoreCard(A.LedgerChunkToken(ARC.n), c)
end
-- the open chunk's size by the codec's bound, kept as rows join it (a row costs its string's bound and a comma)
local function openBase() return bytes({ v = 2, k = ARC.n, rows = {} }) end
local function openMeasure() ARC.ob = bytes({ v = 2, k = ARC.n, rows = encRows(ARC.open) }) end
local function foldIn(e)
    local f = ARC.fold or { c = 0, n = 0, a = e.a, b = e.b, s = {} }
    f.c, f.n = f.c + 1, f.n + e.n
    f.a, f.b = math.min(f.a, e.a), math.max(f.b, e.b)
    addSums(f.s, e.s)
    ARC.fold = f
    return f
end
local function foldOldest(why)
    local e = table.remove(ARC.ch, 1)
    if not e then return false end
    local f = foldIn(e)
    ARC.cache[e.k] = nil
    -- the chunk's rows leave the save; their money stays in the totals, to the credit - and on the folded card itself (`fs`),
    -- so an index that is lost can take them back (#893 review)
    if A.StoreCard and A.NewCard then local c = A.NewCard(); c.v, c.k, c.folded, c.fs, c.rows = 2, e.k, true, entryStr(e), {}; A.StoreCard(A.LedgerChunkToken(e.k), c) end
    local ti, to = 0, 0
    for _, x in pairs(e.s) do ti, to = ti + x.i, to + x.o end
    log(string.format("FOLD archive chunk %d (%d row(s), in %.0f Cr, out %.0f Cr) into the totals - %s; %d row(s) folded in all", e.k, e.n, ti, to, why, f.n))
    return true
end
local function seal()
    if #ARC.open == 0 then return end
    saveOpen()   -- the chunk card holds every row it seals
    local e = { k = ARC.n, n = #ARC.open, a = rowT(ARC.open[1]), b = rowT(ARC.open[#ARC.open]), s = A.LedgerSums(ARC.open) }
    ARC.ch[#ARC.ch + 1] = e
    ARC.cache[e.k] = ARC.open
    ARC.n, ARC.open = ARC.n + 1, {}
    ARC.ob = openBase()
    log("SEAL archive chunk " .. e.k .. ": " .. e.n .. " row(s)")
    if #ARC.ch > A.LedgerDepthChunks() then foldOldest("past the archive's depth") end   -- one per seal (see above)
    -- (measured without the list of unreadable rows, which has its own BAD_BYTES: it never folds a chunk)
    while #ARC.ch > 1 and bytes(axCard(true)) > A.LEDGER.INDEX_BYTES do foldOldest("the archive's index is full") end
end
local function push(r)
    local rb = bytes(rowEnc(r)) + 1
    if not ARC.ob then openMeasure() end
    if #ARC.open > 0 and ARC.ob + rb > A.LEDGER.CHUNK_BYTES then seal() end   -- this row opens the next chunk
    ARC.open[#ARC.open + 1] = r
    ARC.ob = ARC.ob + rb
end
-- rows past KEEP (or past the live card's bytes) MOVE to the archive; returns how many moved
function A.LedgerTrim()
    local rows = A._ledger.rows
    if not (A._ledgerLoaded and ARC.ready) then return 0 end   -- nothing moves before both reads land (#781)
    local keep, n = A.LedgerKeepN(), 0
    local live = bytes({ v = 2, rows = encRows(rows) })
    while #rows > 0 and (#rows > keep or live > A.LEDGER.LIVE_BYTES) do
        local r = table.remove(rows, 1)
        live = live - bytes(rowEnc(r)) - 1
        push(r)
        n = n + 1
    end
    if n > 0 then
        saveOpen(); saveAx(); save()
        log("SPILL " .. n .. " row(s) to the archive (chunk " .. ARC.n .. " now holds " .. #ARC.open .. ")")
    end
    return n
end
function A.LedgerHydrate()
    if A._ledgerHydrated or not A.LoadCard then return end
    A._ledgerHydrated = true
    A.LoadCard(TOKEN, function(card)
        local list = (type(card) == "table") and ((type(card.rs) == "table") and card.rs or card.rows) or nil   -- #893 `rs`; older: `rows`
        if type(list) == "table" then
            local mine = A._ledger.rows
            A._ledger.rows = decRows(list, {})
            for _, r in ipairs(mine) do A._ledger.rows[#A._ledger.rows + 1] = r end   -- rows from before the read stay, newest last
        end
        if ARC.ready and ARC.dirty then ARC.dirty = nil; saveAx() end   -- an unreadable row found here is kept in the index
        A._ledgerLoaded = true
        log("ledger restored: " .. #A._ledger.rows .. " row(s)")
        A.LedgerTrim()   -- #893 past the cap a row moves to the archive, never away
    end)
end
function A.LedgerArcHydrate()
    if ARC.asked or not A.LoadCard then return end
    ARC.asked = true
    A.LoadCard(TOKEN_AX, function(card)
        local on, os, oa, ob = 0, {}, 0, 0
        if type(card) == "table" and tonumber(card.n) then
            ARC.n = math.max(1, math.floor(tonumber(card.n)))
            for _, s in ipairs(type(card.ch) == "table" and card.ch or {}) do
                local e = entryParse(s)
                if e then ARC.ch[#ARC.ch + 1] = e
                else keepBad(s, true); log("archive index entry unreadable - kept as written: " .. tostring(s)) end
            end
            for _, s in ipairs(type(card.bad) == "table" and card.bad or {}) do keepBad(s, true) end
            ARC.fold = foldParse(card.fold)
            on, os = math.floor(tonumber(card.on) or 0), A.LedgerSumsParse(card.os)
            oa, ob = tonumber(card.oa) or 0, tonumber(card.ob) or 0
        end
        local function ready()
            openMeasure()
            ARC.ready = true
            log("archive restored: " .. #ARC.ch .. " chunk(s) held, " .. #ARC.open .. " row(s) in chunk " .. ARC.n
                .. (ARC.fold and (", " .. ARC.fold.n .. " row(s) folded into totals") or ""))
            if ARC.dirty then ARC.dirty = nil; saveAx() end   -- what the scan below took back (or an unreadable row) is kept
            A.LedgerTrim()
        end
        -- #893 review: the index can be BEHIND its chunks - it could not be read (a locked card answers from its shadow, empty
        -- the first time) or the journal gave back an older copy - and the next spill then wrote over chunk cards holding rows,
        -- without a word. So before anything moves, the chunk cards past the index's last are read in turn until one does not
        -- exist: each found is sealed from its own rows (the open chunk before it too), a folded one gives its totals back to the
        -- fold, and one that cannot be read is stepped over, never written. In normal play: one more read, of no card.
        local found, from = 0, nil
        local function scan(k, steps)
            if steps > A.LEDGER.SCAN_MAX then
                log("archive scan passed " .. A.LEDGER.SCAN_MAX .. " chunk cards at chunk " .. k
                    .. ": nothing moves to the archive this session, so nothing can be written over")
                return
            end
            from = from or k
            local tok = A.LedgerChunkToken(k)
            A.LoadCard(tok, function(c)
                local rows = (type(c) == "table" and type(c.rows) == "table") and decRows(c.rows, {}) or {}
                local fe = (type(c) == "table" and c.folded) and entryParse(c.fs) or nil
                if #rows > 0 or (type(c) == "table" and c.folded) or (A.CardLocked and A.CardLocked(tok)) then
                    if #ARC.open > 0 then   -- the "open" chunk was sealed after the index was written
                        local o = ARC.open
                        ARC.ch[#ARC.ch + 1] = { k = ARC.n, n = #o, a = rowT(o[1]), b = rowT(o[#o]), s = A.LedgerSums(o) }
                        ARC.open = {}
                    end
                    if #rows > 0 then
                        ARC.ch[#ARC.ch + 1] = { k = k, n = #rows, a = rowT(rows[1]), b = rowT(rows[#rows]), s = A.LedgerSums(rows) }
                    elseif fe then foldIn(fe)
                    elseif type(c) == "table" and c.folded then log("archive chunk " .. k .. " was folded; its totals were in the index")
                    else log("archive chunk " .. k .. " could not be read: stepped over, never written (its text is kept for repair)") end
                    found = found + 1
                    return scan(k + 1, steps + 1)
                end
                if #ARC.open == 0 then ARC.n = k end   -- the archive ends here: the next chunk is the first with no card
                if found > 0 then
                    ARC.dirty = true
                    log("archive index behind its chunks: " .. found .. " recovered (chunks " .. from .. "-" .. (k - 1) .. "), nothing written over")
                end
                ready()
            end)
        end
        if on <= 0 then scan(ARC.n, 0); return end
        A.LoadCard(A.LedgerChunkToken(ARC.n), function(c2)
            if type(c2) == "table" and type(c2.rows) == "table" and #c2.rows > 0 then
                decRows(c2.rows, ARC.open)
            elseif type(c2) == "table" and c2.folded and entryParse(c2.fs) then
                -- (an older index: its open chunk has since been sealed AND folded - the card's own totals are the whole chunk)
                foldIn(entryParse(c2.fs))
                log("archive chunk " .. ARC.n .. " was folded after the index was written: its own totals taken back")
                ARC.n, ARC.dirty = ARC.n + 1, true
            else
                -- the open chunk could not be read: its rows are gone from the save, but its money is not - the index carried
                -- its sums, so it is sealed from them, exact to the credit
                ARC.ch[#ARC.ch + 1] = { k = ARC.n, n = on, a = oa, b = ob, s = os }
                log("archive chunk " .. ARC.n .. " could not be read: its " .. on .. " row(s) are kept as exact totals in the index")
                ARC.n = ARC.n + 1
            end
            scan(ARC.n + ((#ARC.open > 0) and 1 or 0), 0)
        end)
    end)
end
-- the page's view of the archive (aic_account.lua): chunks held (oldest first), the open chunk's rows, the fold
function A.LedgerArchive()
    if not ARC.asked and A.LedgerArcHydrate then pcall(A.LedgerArcHydrate) end
    return ARC
end
-- one sealed chunk's rows, read on demand and kept for the session; cb(rows) when they land (nil when unreadable)
function A.LedgerChunkRows(k, cb)
    k = tonumber(k)
    if not k then return nil end
    if ARC.cache[k] then return ARC.cache[k] end
    if ARC.loading[k] or not A.LoadCard then return nil end
    ARC.loading[k] = true
    A.LoadCard(A.LedgerChunkToken(k), function(c)
        ARC.loading[k] = nil
        local rows = (type(c) == "table" and type(c.rows) == "table") and decRows(c.rows, {}) or {}
        if not (type(c) == "table" and type(c.rows) == "table") then log("archive chunk " .. k .. " could not be read (its totals stay in the index)") end
        ARC.cache[k] = rows
        if cb then pcall(cb, rows) end
    end)
    return ARC.cache[k]
end
-- pure-ish: every credit on record, by cause - live + open chunk + sealed chunks' sums + the fold (the gate's conservation sum)
function A.LedgerGrandSums()
    if not ARC.asked and A.LedgerArcHydrate then pcall(A.LedgerArcHydrate) end
    local s = A.LedgerSums(A._ledger.rows)
    A.LedgerSums(ARC.open, s)
    for _, e in ipairs(ARC.ch) do addSums(s, e.s) end
    if ARC.fold then addSums(s, ARC.fold.s) end
    return s
end

-- pure: one MD row -> { d, day, why, who [, t, what, by, tag] } (#893: t = game seconds; what / by / tag are optional)
function A.LedgerParse(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do if q[k]==nil then q[k] = v end end
    local d = tonumber(q.d)
    if not d or d~=d or math.abs(d)>90071992547409 then return nil end
    local r = { d = rounded(d), day = tonumber(q.day) or 0, why = tostring(q.why or ""), who = tostring(q.who or "") }
    if tonumber(q.t) then r.t = math.floor(tonumber(q.t)) end
    if q.what and q.what ~= "" then r.what = q.what end
    if q.by and q.by ~= "" then r.by = q.by end
    if q.tag and q.tag ~= "" then r.tag = q.tag end
    local ik=tonumber(q.ik)
    if ik then
        if r.d~=0 or ik~=ik or ik<=0 or ik>90071992547409 then return nil end
        r.ik=rounded(ik)
    end
    if r.d == 0 and not r.tag and not r.ik then return nil end   -- a move that did not happen is no row; a tagged zero row is kept, never drawn
    return r
end
-- the game clock, in seconds (aic_uix GameSeconds: C.GetCurrentGameTime - the clock MD's player.age reads)
function A.LedgerNow()
    local t = 0
    if A.GameSeconds then local ok, v = pcall(A.GameSeconds); if ok then t = tonumber(v) or 0 end end
    if t <= 0 and GetCurTime then local ok, v = pcall(GetCurTime); if ok then t = tonumber(v) or 0 end end
    return t
end
-- pure: how long ago, as a player reads it - "12 min ago", "7 h ago"; a row from before #893 knows only its hour. Never "day N"
-- (#893 defect 1: that number was game HOURS).
function A.LedgerAgo(r, now)
    now = tonumber(now) or 0
    if now <= 0 or type(r) ~= "table" then return "" end
    local t = tonumber(r.t)
    if t then
        local s = math.max(0, now - t)
        if s < 60 then return "just now" end
        if s < 3600 then return math.floor(s / 60) .. " min ago" end
        return math.floor(s / 3600) .. " h ago"
    end
    local h = math.floor(now / 3600) - math.floor(tonumber(r.day) or 0)
    if h < 1 then return "within the hour" end
    return h .. " h ago"
end
-- pure: newest first, as a player reads a statement ("-30,000 Cr: signing fee for Sam Holt, to Argon Federation (3 h ago)")
local function credits(n)
    local whole,tail=amount(math.abs(n)):match("^(%d+)(.*)$")
    local s = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. tail
    return ((n < 0) and "-" or "+") .. s .. " Cr"
end
A.LedgerCredits = credits
-- CLAUDE (Codex paused) 605 (live 604, POWER > YOUR ACCOUNT: "sold ... from ARG Food Ration Factory I", "bought ... to ARG Wheat
-- Farm I"): goods move the other way to the money. A trade row reads by its goods - sold TO the buyer, bought FROM the seller;
-- every other row by its money. Pure. -> ", to " | ", from "
function A.LedgerWhoWord(r)
    local why = tostring(type(r) == "table" and r.why or "")
    -- 607 (live 605: "from station surplus: EYY-634, from Basic Trading Station"): a cause that says it does not say it twice
    if why:find("^from station surplus") or why:find("^to station account") then return ", " end
    if why:find("^sold ") then return ", to " end
    if why:find("^bought ") then return ", from " end
    return ((tonumber(type(r) == "table" and r.d) or 0) < 0) and ", to " or ", from "
end
function A.LedgerLines(rows, n, now)
    now = now or A.LedgerNow()
    local out = {}
    for i = #(rows or {}), 1, -1 do
        local r = rows[i]
        if (tonumber(r.d) or 0) ~= 0 or (tonumber(r.ik) or 0)>0 then
            local ago = A.LedgerAgo(r, now)
            out[#out + 1] = ((tonumber(r.ik) or 0)>0 and ("IN KIND, worth "..amount(r.ik).." Cr; no credits moved") or credits(r.d)) .. ": " .. r.why .. ((r.what and r.what ~= "") and (" [" .. r.what .. "]") or "") .. ((r.who ~= "") and (A.LedgerWhoWord(r) .. r.who) or "")
                .. ((ago ~= "") and (" (" .. ago .. ")") or "")
            if #out >= (n or A.LEDGER.TELL) then break end
        end
    end
    return out
end
-- pure: is the player asking about money?
local MONEY = { "money", "credit", "cr ", "spent", "spend", "paid", "pay ", "payment", "account", "funds", "cost", "fee", "where did", "balance" }
function A.LedgerAsked(said)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, w in ipairs(MONEY) do if t:find(w, 1, true) then return true end end
    return false
end
-- the facts his own officers are given when he asks
function A.LedgerPromptBlock(ctx, said)
    if type(ctx) ~= "table" or tostring(ctx.real_facid or "") ~= "player" or not A.LedgerAsked(said) then return "" end
    if not A._ledgerHydrated then A.LedgerHydrate() end
    local L = A.LedgerLines(A._ledger.rows, A.LEDGER.TELL)
    if #L == 0 then return " YOUR COMMANDER'S ACCOUNT: nothing has been paid or received through our dealings on record." end
    return " YOUR COMMANDER'S ACCOUNT - what our dealings paid and received, from the engine's own record (newest first; if he"
        .. " asks where money went, answer from THIS, in your own words, and do not invent anything else):\n- " .. table.concat(L, "\n- ")
end

-- A2b: MD money deltas and native trade receipts share one append/archive owner.
function A.LedgerAdd(r)
    if type(r) ~= "table" then return false end
    if not A._ledgerHydrated then A.LedgerHydrate() end
    if not ARC.asked then A.LedgerArcHydrate() end
    A._ledger.rows[#A._ledger.rows + 1] = r
    if A.LedgerTrim() == 0 then save() end   -- #893 past the cap the oldest row moves to the archive (the trim saves)
    log("LEDGER " .. credits(r.d) .. " " .. r.why .. ((r.who ~= "") and (" (" .. r.who .. ")") or ""))
    if A.AcctOnRow then pcall(A.AcctOnRow, r) end   -- #893 the account page, if it is open
    return true
end
function A.LedgerHasTag(tag)
    if not tag or tag == "" then return false end
    if not ARC.asked and A.LedgerArcHydrate then pcall(A.LedgerArcHydrate) end
    for _, rows in ipairs({ A._ledger.rows, ARC.open }) do
        for _, r in ipairs(rows or {}) do if r.tag == tag then return true end end
    end
    for _, rows in pairs(ARC.cache or {}) do
        for _, r in ipairs(rows) do if r.tag == tag then return true end end
    end
    return false
end
if RegisterEvent then
    RegisterEvent("AIChat.ledger", function(_, param)
        local r = A.LedgerParse(param)
        if r then A.LedgerAdd(r) end
    end)
end
if A.GuardStore then
    A.GuardStore(TOKEN, save, A.LedgerHydrate)          -- #781 never write before the read
    A.GuardStore(TOKEN_AX, saveAx, A.LedgerArcHydrate)  -- #893 the archive's index, read at load like the rows
end
log("aic_ledger.lua loaded")
