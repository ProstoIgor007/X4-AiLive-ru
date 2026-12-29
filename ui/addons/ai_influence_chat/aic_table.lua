-- ============================================================================================
-- AI INFLUENCE - THE NEGOTIATION TABLE (SPEC-625 N1, GH #33; design 1f grown into Ken's two-sided table)
--
-- Ken, 2026-10-22: "it works like in total war where we offer, counter offer, etc and the offers and counter offers are
-- visible on two sides of the UI screen ... and the value of each thing, and the relative value of the entire offer in
-- the middle, and that is affected by all the personality traits, as well as the dice system".
--
-- YOU GIVE | THE BALANCE | THEY GIVE. Every row is an engine item with its value AS THE COUNTERPART SEES IT and why; the
-- middle is its read (design 1f: "Odds are the deterministic pressure read, not the model's opinion. The model only
-- chooses inside them."), its patience, and the arguments (the dice). PROPOSE sends the table; the counterpart answers
-- inside its band - accept, a counter (its counter becomes the table), or break off. The arithmetic is aic_negotiate.lua
-- (pure, gated); this file is the screen and the glue. Signing is the next slice (N1c) and is shown, disabled, with why.
--
-- Render constraints (proven in game, aic_sheet.lua): addTable(N) above ~12 refuses the whole frame; column widths are
-- immutable after the first addRow(); fontsize is FONT units; ASCII only in rendered literals.
-- ============================================================================================

local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end

AIC_Table_Menu = { name = "AIC_Table", layer = 4, active = false }
local tbl = AIC_Table_Menu
-- #108: the table's own tunables (SETTINGS > ECONOMIC > NEGOTIATION "Credit steps at the table" -> e_negStep, aic_tune.lua)
AI_Influence = AI_Influence or {}
AI_Influence.NEGT = AI_Influence.NEGT or { step = 1000000 }
-- pure: a typed sum at the table -> whole credits, or nil when unreadable. The comm's grammar (aic_menu parseCredits: '250k',
-- '1.5m', '1 000 000', '20,000 Cr'), plus 0 so a side can be cleared.
function AI_Influence.NegParseCredits(s)
    s = string.lower(tostring(s or "")):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("%s*credits?$", ""):gsub("%s*cr$", ""):gsub("[,%s']", "")
    local n, suf = s:match("^(%d+%.?%d*)([km]?)$")
    local v = n and tonumber(n)
    if not v then return nil end
    if suf == "k" then v = v * 1000 elseif suf == "m" then v = v * 1000000 elseif n:find("%.") then return nil end
    return math.max(0, math.floor(v + 0.5))
end

local function log(m) if DebugError then DebugError("[AICHAT][TABLE] " .. tostring(m)) end end

local TOK = {
    panel   = { r =   3, g =  10, b =  18, a = 90 },
    header  = { r =  15, g =  82, b = 136, a = 60 },
    label   = { r = 143, g = 182, b = 216, a = 100 },
    value   = { r = 226, g = 240, b = 253, a = 100 },
    heading = { r = 207, g = 230, b = 251, a = 100 },
    accent  = { r = 124, g = 200, b = 255, a = 100 },
    good    = { r =  70, g = 217, b =  92, a = 100 },
    npc     = { r = 255, g = 176, b =  84, a = 100 },
    bad     = { r = 226, g =  96, b =  76, a = 100 },
    dim     = { r = 120, g = 140, b = 160, a = 100 },
}

-- one character per UTF-8 sequence (live #634g: "30<U+202F>M" showed as "30   M", an em dash as three spaces)
local UTF = { ["\226\128\148"] = "-", ["\226\128\147"] = "-", ["\226\128\152"] = "'", ["\226\128\153"] = "'",
              ["\226\128\156"] = '"', ["\226\128\157"] = '"', ["\226\128\166"] = "...", ["\194\160"] = " ",
              ["\226\128\175"] = " ", ["\226\128\137"] = " ", ["\226\128\138"] = " " }
local function ascii(s)
    s = tostring(s or "")
    local out = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local b = ch:byte(1)
        local A = rawget(_G, "AI_Influence")   -- 739 (GitHub #139): a Cyrillic letter stays
        out[#out + 1] = (#ch == 1 and b >= 32 and b <= 126) and ch or UTF[ch] or ((A and A.KeepGlyph and A.KeepGlyph(ch)) and ch)
            or ((#ch > 1 or b == 9 or b == 10) and " " or "")
    end
    return (table.concat(out):gsub("  +", " "):gsub("%s+$", ""))
end
local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end

local function br() return rawget(_G, "AI_Influence") end
local function M(v) local A = br(); return (A and A.NegMoney) and A.NegMoney(v) or tostring(v) end

-- ---------------------------------------------------------------- the live session
-- AI_Influence._neg = { fac, fname, who, seed, avail = {you, them}, on = {you = {}, them = {}}, credits = {you, them},
--                      money, acct, view, card, round, patience, state = open|waiting|agreed|ended, say, argued, argueTier }

local function view(sess)
    local A = br()
    local pic = A._strat and A._strat[sess.fac]
    if pic then sess.view = A.NegView(pic, A._strat); sess.rel = pic.relp or sess.rel end
    local items = A.NegTableItems(sess)
    local b = A.NegBalance(items, sess.view)
    local tol = A.NegTolerance({ trust = sess.card.trust, bond = sess.card.bond, rel = sess.rel, greed = sess.card.greed,
        completed = sess.done, failed = sess.failed, gouged = sess.gouged, resent = sess.card.resent, fear = sess.card.fear, dice = sess.argueTier })
    local read = A.NegRead(b.pct, tol, sess.patience - sess.round)
    if A.NegTrustGate then A.NegTrustGate(read, b, sess.rel, sess.argueTier) end   -- #667 the trust ladder
    return items, b, tol, read
end

local function ceilingFor(sess, value)
    local A = br()
    if not (A and A.TreasuryCeiling and A.TreasuryPic) or A.TREASURY_ENABLED == false or tostring(sess.acct) == "1" then return nil end
    local pic = A.TreasuryPic(sess.fac)
    if not pic then return nil end
    return (A.TreasuryCeiling(pic, value, A._strat, A.TreasuryEntry and A.TreasuryEntry(sess.fac) or nil))
end

local function propose(retry)
    local A, sess = br(), br() and br()._neg
    if not (sess and (sess.state == "open" or retry) and A.SendDirect) then return end
    local items, b, tol, read = view(sess)
    sess.state = "waiting"
    sess.talk = sess.talk or {}
    if not retry then
        sess.round = sess.round + 1
        sess.redo = nil
        local words = tostring(sess.words or ""):gsub("^%s+", ""):gsub("%s+$", "")
        sess.talk[#sess.talk + 1] = { who = "You", text = (words ~= "") and words or "Here is my offer." }
        sess.words = ""
    end
    local prompt = A.NegPrompt(sess, b, read, tol)
    log("AIC NEG round " .. sess.round .. " -> " .. tostring(sess.fac) .. ": balance " .. math.floor(b.pct * 100) .. "% tol "
        .. math.floor(tol * 100) .. "% read " .. read.accept .. "/" .. read.counter .. "/" .. read.breakoff)
    -- LAYERS-1 (live 840: the table's rounds went out on the TALK model): a negotiation is diplomacy with a realm, so it is the
    -- LEADERS layer (SETTINGS > OTHER > MODELS "LEADERS model"); an empty LEADERS model is still the default
    A.SendDirect({ { role = "system", content = prompt } }, { max_tokens = 900, response_format = { type = "json_object" }, cat = "conv", role = "leaders" }, function(ok, reply)
        local s2 = br()._neg
        if s2 ~= sess then return end   -- the table was closed meanwhile
        local _, b2 = view(sess)
        local v, why = A.NegReadAnswer(ok and reply or nil, sess, read, ceilingFor(sess, b2.gain))
        if not v and not retry then
            -- asked again ONCE with the reason (the council's re-ask pattern); a second miss is held
            sess.redo = tostring(why or "the answer could not be read")
            log("AIC NEG answer unusable (" .. sess.redo .. ") - asking again | raw " .. tostring(reply):gsub("%s+", " "):sub(1, 300))
            return propose(true)
        end
        sess.redo = nil
        if not v then
            sess.state = "open"
            sess.say = tostring(sess.who) .. " hesitates. Make your offer again."   -- the reason is in the log
            -- #108 (UI-16): an unusable answer is no round of theirs - the round rolls back, and the record says so instead of a "..."
            -- in their mouth (their patience is not spent on our failure to read them)
            sess.round = math.max(0, (tonumber(sess.round) or 1) - 1)
            sess.talk[#sess.talk + 1] = { rec = true, who = "RECORD", text = "No answer came through - this round was not counted. Make your offer again." }
            log("AIC NEG answer held (" .. tostring(why) .. "), round rolled back to " .. sess.round .. ": " .. tostring(reply):sub(1, 200))
        else
            sess.say = v.say ~= "" and v.say or nil
            if sess.say then sess.talk[#sess.talk + 1] = { who = sess.who, text = sess.say } end
            sess.argued, sess.argueTier = nil, nil   -- an argument shapes one round
            sess.hull, sess.hullWhy = v.hull, v.hullWhy   -- #668 their plan for your hulls, with this answer
            if v.answer == "accept" then
                sess.state = "agreed"
            elseif v.answer == "break_off" then
                sess.state = "ended"
            else
                A.NegApplyCounter(sess, v)
                A.NegShipSync(sess)   -- #658 a service they left out is refused; one they kept is re-priced
                sess.theirs = true   -- the table IS their counter until the player touches it
                sess.state = (sess.round >= sess.patience) and "ended" or "open"
                if sess.state == "ended" then
                    -- #108 (UI-16): the code ends the talks when patience runs out - a labelled record line, never words put in their mouth
                    sess.talk[#sess.talk + 1] = { rec = true, who = "RECORD", text = "Their patience has run out - they will not sit another round. These terms stand or fall as they are." }
                end
            end
            -- #108 (UI-16): when their answer was READ as something it did not say (a counter read as acceptance, a hull matched
            -- by class), the record says so under their words (Gemini's NegNoteLine, cdc09641)
            local noteLine = A.NegNoteLine and A.NegNoteLine(v)
            if noteLine then sess.talk[#sess.talk + 1] = { rec = true, who = "RECORD", text = noteLine } end
            log("AIC NEG " .. tostring(sess.fac) .. " " .. v.answer .. (v.note and (" [" .. v.note .. "]") or "") .. ": " .. tostring(sess.say):sub(1, 160)
                .. " | raw " .. tostring(reply):gsub("%s+", " "):sub(1, 400))
        end
        tbl.refresh()
    end)
    tbl.refresh()
end

local ARGS = { { id = "persuade", label = "PERSUADE" }, { id = "bribe", label = "BRIBE" }, { id = "threaten", label = "THREATEN" }, { id = "deceive", label = "DECEIVE" } }

-- DEC-118 half 1 (Ken 2026-11-07): a secret of theirs you hold weighs at the table - SECRET +10, TOP SECRET +15 on every argument
-- roll with that realm; the dice stay and the ceiling stays (aic_world.lua WorldSecretHeldFrom; OFF = 0)
function AI_Influence.NegSecretMerit(fac)
    local A = br()
    local ok, held = pcall(function() return A and A.WorldSecretHeldFrom and A.WorldSecretHeldFrom(fac) end)
    held = ok and tonumber(held) or 0
    return (held >= 3) and 15 or ((held == 2) and 10 or 0)
end
local function argChance(sess, id)
    local A = br()
    if not (A and A.DndChance and A.DndPlayerStats) then return 50 end
    local intent = ({ persuade = { id = "persuade", P = "negotiation", R = "duty", base = 30 }, bribe = { id = "bribe", P = "leverage", R = "duty", base = 40 },
        threaten = { id = "threaten", P = "resolve", R = "nerve", base = 45 }, deceive = { id = "deceive", P = "guile", R = "suspicion", base = 35 } })[id]
    local ok, c = pcall(function()
        local stats = A.DndPlayerStats({ standing = sess.standing, pmoney = sess.money }, sess.card)
        local traits = { greed = sess.card.greed or 5, duty = sess.card.duty or 5, nerve = sess.card.nerve or 5, suspicion = sess.card.suspicion or 5 }
        return A.DndChance(intent, stats, traits, sess.card.trust, sess.card)
    end)
    c = ok and tonumber(c) or 50
    local sm = AI_Influence.NegSecretMerit(sess.fac)
    if sm > 0 then c = math.min(95, c + sm) end
    return c
end
local LANDED = { EXCEPTIONAL = "it struck home", SUCCESS = "it landed", PARTIAL = "half-heard", FAIL = "it fell flat", CATASTROPHIC = "it backfired" }
local function band(c) return (c > 85 and "near-certain") or (c > 65 and "likely") or (c > 45 and "even") or (c > 25 and "risky") or "long shot" end

-- persist a mark (#637) on the counterpart's card, with the fact its next conversation will read
local function markCard(sess, mark)
    local A = br()
    if not (sess and sess.seed and tostring(sess.seed) ~= "" and A.LoadCard and A.StoreCard) then return end
    local tok = "npc" .. string.gsub(tostring(sess.seed), "%-", "m")
    A.LoadCard(tok, function(c)
        c = (type(c) == "table") and c or (A.NewCard and A.NewCard() or {})
        A.NegApplyMark(c, mark)
        if mark.fact and A.AddCardFact then pcall(A.AddCardFact, c, mark.fact, "game_observed", 12, "relationship") end
        A.StoreCard(tok, c)
        log("AIC NEG mark on " .. tok .. ": trust " .. tostring(c.trust) .. " fear " .. tostring(c.fear) .. " resent " .. tostring(c.resent)
            .. " lies " .. tostring(c.lies))
    end)
end

-- THE PAYMENT LAW (Ken 2026-10-27, law row "A payment needs a second press"): the first press on BRIBE only names the sum and
-- who gets it; a second press within BRIBE_ARM_S, at the same price in the same round, rolls and pays (if taken). A timeout,
-- a new price or a new round re-arms - it never pays.
local BRIBE_ARM_S = 10
local function nowReal() return (GetCurRealTime and GetCurRealTime()) or 0 end
local function bribeArmed(sess, cost, now)
    local a = sess and sess.bribeArm
    return a ~= nil and a.cost == cost and a.round == sess.round and ((now or 0) - (a.t or 0)) <= BRIBE_ARM_S
end

local function argue(id)
    local A, sess = br(), br() and br()._neg
    if not (sess and sess.state == "open") or sess.argued then return end
    local chance = argChance(sess, id)
    local cost = 0
    if id == "bribe" then
        local _, b0 = view(sess)
        cost = A.NegBribeCost(b0.gain, b0.loss)
        if cost <= 0 or (tonumber(sess.money) or 0) < cost then return end   -- #649 nothing to bribe for, or you cannot pay it
        local now = nowReal()
        if not bribeArmed(sess, cost, now) then
            sess.bribeArm = { t = now, cost = cost, round = sess.round }
            log("AIC NEG bribe ARMED " .. cost .. " Cr to " .. tostring(sess.who) .. " of " .. tostring(sess.fac) .. " - a second press within " .. BRIBE_ARM_S .. " s pays")
            tbl.refresh()
            return
        end
        sess.bribeArm = nil
    end
    local tier, roll = A.NegArgueTier(chance, tostring(sess.seed or sess.fac), sess.round, id)
    sess.argued, sess.argueTier = id, tier
    log("AIC NEG argue " .. id .. " chance " .. chance .. " roll " .. roll .. " -> " .. tier .. ((cost > 0) and (" (bribe " .. cost .. " Cr)") or ""))
    if id == "bribe" and A.NegBribeTaken(tier) and AddUITriggeredEvent then
        -- #649 taken = paid: the engine checks the balance, takes it, and reads it back
        local pid = A.PayId and A.PayId("bribe") or ""   -- the id of the second press: MD takes it once and pays their treasury
        pcall(function() AddUITriggeredEvent("ai_influence", "neg_bribe", { fac = tostring(sess.fac), amt = cost, pid = pid }) end)
        sess.money = math.max(0, (tonumber(sess.money) or 0) - cost)
        sess.bribed = (sess.bribed or 0) + cost
    end
    -- #637 the mark it leaves outlives the table: on this session now, and on their card
    local mark = A.NegAfter(id, tier)
    if mark then
        A.NegApplyMark(sess.card, mark)
        if mark.patience then sess.patience = math.max(sess.round, sess.patience + mark.patience) end
        markCard(sess, mark)
    end
    -- #108 (UI-16): the marks were stored and never told - the screen said only 'THREATEN: it backfired'. What the argument
    -- cost or won is now a RECORD line: the bribe they pocketed, the patience it cost, and what it leaves on them
    local words = {}
    -- (paygate runs this function on its own: the file's local helpers may be absent there)
    local _asc, _M, _LD = (type(ascii) == "function") and ascii or tostring, (type(M) == "function") and M or tostring, (type(LANDED) == "table") and LANDED or {}
    if id == "bribe" and cost > 0 and A.NegBribeTaken(tier) then words[#words + 1] = _asc(sess.who) .. " pocketed " .. _M(cost) .. " Cr" end
    if mark then
        if (tonumber(mark.patience) or 0) < 0 then words[#words + 1] = "their patience " .. tostring(mark.patience) end
        if (tonumber(mark.fear) or 0) > 0 then words[#words + 1] = "they fear you more" end
        if (tonumber(mark.trust) or 0) < 0 then words[#words + 1] = "trust lost" elseif (tonumber(mark.trust) or 0) > 0 then words[#words + 1] = "trust gained" end
        if (tonumber(mark.resent) or 0) > 0 then words[#words + 1] = "they will remember it" end
    end
    if #words > 0 then
        sess.talk = sess.talk or {}
        sess.talk[#sess.talk + 1] = { rec = true, who = "RECORD", text = string.upper(id:sub(1, 1)) .. id:sub(2) .. " - " .. tostring(_LD[tostring(tier)] or tier)
            .. ": " .. table.concat(words, "; ") .. "." }
    end
    tbl.refresh()
end

-- ---------------------------------------------------------------- the screen
-- Ken: "I don't want to look at a giant list of everything, it's overwhelming ... they should be drop down menus" and
-- "there is no conversation window in this perspective". Each side shows only what is ON the table; everything else is
-- one drop-down per category. Categories with nothing to offer stay greyed (stations, sectors and wares open in later
-- slices). The conversation runs along the bottom; PROPOSE sends your words with the table.
-- sectors are out until we know what giving one means (Ken, 2026-10-22); wares come with the cargo executor (N2)
local CATS = { { key = "ship", label = "Ships" }, { key = "ware", label = "Wares" }, { key = "station", label = "Stations" } }

-- #92 C2 (live 812, TV): opening Wares > Food > Food Rations pushed the conversation - and PROPOSE, WALK AWAY, ARRANGE SHIPPING -
-- under the NPC video. Each side list now scrolls inside SIDE_ROWS rows, and the conversation always starts below that height.
local SIDE_ROWS = 9
-- #92 (live 813): a capped list rebuilt on every click opened at its top again - the player scrolled to Food Rations, opened it,
-- and was thrown back up. Each side list keeps its place across redraws, as the hub does (#848: GetTopRow before, setTopRow after).
tbl._kept, tbl._scroll = tbl._kept or {}, tbl._scroll or {}
local function keepScroll(key, t)
    local s = tbl._scroll[key]
    if s and (tonumber(s.top) or 0) > 1 then pcall(function() t:setTopRow(s.top) end) end
    tbl._kept[key] = t
end
local function captureScroll()
    local s = {}
    for key, t in pairs(tbl._kept or {}) do
        if type(t) == "table" and t.id then
            local okT, top = pcall(GetTopRow, t.id)
            if okT and tonumber(top) then s[key] = { top = tonumber(top) } end
        end
    end
    tbl._scroll, tbl._kept = s, {}
end
local function sideTable(frame, x, y, w, title, side, sess, tab)
    local t = frame:addTable(6, { tabOrder = tab, x = x, y = y, width = w, maxVisibleHeight = Helper.scaleY(31) * SIDE_ROWS,
                                  backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
    t:setColWidthPercent(1, 40)
    t:setColWidthPercent(2, 24)
    t:setColWidthPercent(3, 9)
    t:setColWidthPercent(4, 9)
    t:setColWidthPercent(5, 9)
    local rows = 0
    local hr = t:addRow(false, {})
    hr[1]:setColSpan(6):createText(title, { color = TOK.heading, fontsize = font(11) })
    rows = rows + 1
    local A = br()
    local editable = sess.state == "open"
    local any = false
    for _, it in ipairs(sess.avail[side] or {}) do
        if sess.on[side][it.id] then
            any = true
            local v, why = A.NegItemValue(it, sess.view)
            local r = t:addRow(true, {})
            local desc = (it.kind == "ship") and (ascii(it.label) .. "  hull " .. tostring(it.hull) .. "%")
                or (it.kind == "station") and (ascii(it.label) .. "  " .. ascii(it.sector))
                or (it.kind == "ware") and ascii(A.NegItemLabel(it))
                or (it.kind == "service") and ascii(it.short or it.label)
                or ascii(it.label)
            r[1]:createText(desc, { color = it.gated and TOK.dim or TOK.value, fontsize = font(9), mouseOverText = it.gated })
            -- #654 the market value, and why they feel as they do - in words; their own number stays theirs
            local _why = A.NegWhyWords(it, sess.view)
            r[2]:createText((it.kind == "sector") and "-" or (M(A.NegMarketValue(it)) .. " Cr"), { color = it.gated and TOK.dim or TOK.value, halign = "right", fontsize = font(9),
                mouseOverText = it.gated or ("market value" .. ((it.repair or 0) > 0 and (", after " .. M(it.repair) .. " Cr of repairs") or "")) })
            if _why ~= "" and not it.gated then
                t:addRow(false, {})[1]:setColSpan(6):createText("  " .. ascii(_why), { color = TOK.npc, fontsize = font(8) })
                rows = rows + 1
            end
            r[6]:createButton({ active = editable, mouseOverText = "Take it off the table" }):setText("-", { halign = "center" })
            r[6].handlers.onClick = function() sess.on[side][it.id] = nil; sess.theirs = nil; tbl.refresh() end
            if it.kind == "ware" then
                -- #647 the amount, against the real stock
                local ar = t:addRow(true, {})
                ar[1]:setColSpan(2):createText("  amount " .. M(it.qty) .. " of " .. M(it.stock) .. " in stock", { color = TOK.label, fontsize = font(8) })
                for _, st in ipairs({ { 3, -1000, "-1k" }, { 4, 1000, "+1k" }, { 5, 0, "MAX" } }) do
                    ar[st[1]]:createButton({ active = editable }):setText(st[3], { halign = "center" })
                    ar[st[1]].handlers.onClick = function()
                        it.qty = (st[2] == 0) and it.stock or math.max(1, math.min(it.stock, it.qty + st[2]))
                        sess.theirs = nil; tbl.refresh()
                    end
                end
                rows = rows + 1
            end
            rows = rows + 1
        end
    end
    if not any then
        t:addRow(false, {})[1]:setColSpan(6):createText("Nothing yet.", { color = TOK.dim, fontsize = font(9) })
        rows = rows + 1
    end
    -- credits
    local cr = math.floor(sess.credits[side] or 0)
    local r = t:addRow(true, {})
    r[1]:createText("Credits", { color = cr > 0 and TOK.value or TOK.dim, fontsize = font(9) })
    local cap = (side == "you") and (sess.money or 0) or (ceilingFor(sess, 0) or 10 ^ 12)
    -- #108 (UI-16): a sum can be TYPED as well as stepped ('250k', '1.5m', '1 000 000') - the comm's credit grammar; the same cap
    -- as the steppers; a blank or unreadable entry changes nothing. Read-only sides keep the plain figure.
    if editable and Helper and Helper.standardButtonHeight then
        r[2]:createEditBox({ height = Helper.standardButtonHeight, defaultText = M(cr) .. " Cr", maxChars = 16, selectTextOnActivation = true })
        r[2].handlers.onEditBoxDeactivated = function(_, text, tc)
            if not tc then return end
            local v = A.NegParseCredits and A.NegParseCredits(text)
            if v == nil then return end
            sess.credits[side] = math.max(0, math.min(cap, v)); sess.theirs = nil; tbl.refresh()
        end
    else
        r[2]:createText(M(cr) .. " Cr", { color = cr > 0 and TOK.value or TOK.dim, halign = "right", fontsize = font(9) })
    end
    -- #108 (UI-16): the steppers moved only 1M / 10M - a station-sized deal could not be set. SETTINGS > ECONOMIC > NEGOTIATION
    -- "Credit steps at the table" (e_negStep -> A.NEGT.step): the small buttons move one step, the large ten
    local s1 = math.max(1000, math.floor(tonumber(((br() or {}).NEGT or {}).step) or 1000000))
    local function short(v) return (v >= 1000000) and (math.floor(v / 1000000) .. "M") or (math.floor(v / 1000) .. "K") end
    for _, st in ipairs({ { 3, -10 * s1, "-" .. short(10 * s1) }, { 4, -s1, "-" .. short(s1) }, { 5, s1, "+" .. short(s1) }, { 6, 10 * s1, "+" .. short(10 * s1) } }) do
        r[st[1]]:createButton({ active = editable }):setText(st[3], { halign = "center" })
        r[st[1]].handlers.onClick = function()
            sess.credits[side] = math.max(0, math.min(cap, (sess.credits[side] or 0) + st[2])); sess.theirs = nil; tbl.refresh()
        end
    end
    rows = rows + 1
    -- #635b ONE control with sub-categories (Ken: "We just need one drop down. That within that drop down, there are sub
    -- drop downs or sub categories"). X4's drop-down cannot nest, so this is vanilla's collapsible tree (the property-list
    -- pattern): ADD TO THE TABLE opens Ships / Stations; each opens its groups; the last level lists the items to add.
    -- Ships: size and role > type > ship.  Stations: type > sector > station (highest value first).
    sess.pick = sess.pick or {}
    local pk = sess.pick[side] or { exp = {} }
    sess.pick[side] = pk
    local tr = t:addRow(true, {})
    tr[1]:setColSpan(6):createButton({ active = editable }):setText((pk.open and "[-] " or "[+] ") .. "ADD TO THE TABLE", { halign = "left", fontsize = font(9) })
    tr[1].handlers.onClick = function() pk.open = not pk.open; tbl.refresh() end
    rows = rows + 1
    if pk.open and editable then
        local function node(label, key, depth)
            local r = t:addRow(true, {})
            local open = pk.exp[key]
            r[1]:setColSpan(6):createButton({ active = true }):setText(string.rep("    ", depth) .. (open and "[-] " or "[+] ") .. label,
                { halign = "left", fontsize = font(9) })
            r[1].handlers.onClick = function() pk.exp[key] = not pk.exp[key] or nil; tbl.refresh() end
            rows = rows + 1
            return open
        end
        -- one row per item you can add (the tree's last level, the Find results and the Recent row share it)
        local function leaf(it, depth)
            local r = t:addRow(true, {})
            r[1]:setColSpan(6):createButton({ active = not (it.kind == "ware" and it.gated), mouseOverText = it.gated or "Put it on the table" })
                :setText(string.rep("    ", depth) .. ((it.kind == "ware")
                    and (ascii(it.label) .. " - " .. ascii(it.stationName) .. " (" .. ascii(it.sector) .. ")  stock " .. M(it.stock) .. "  at " .. M(it.unit) .. " Cr")
                    or (ascii(it.label) .. "  " .. ascii(it.id) .. "   " .. M(A.NegMarketValue(it)) .. " Cr")),
                    { halign = "left", fontsize = font(9), color = it.gated and TOK.dim or nil })
            r[1].handlers.onClick = function()
                sess.on[side][it.id] = true; sess.theirs = nil
                A.NegRecentPush(it)   -- #656
                tbl.refresh()
            end
            rows = rows + 1
        end
        local function walk(cat, prefix, key, depth)
            local groups, leaves = A.NegGroups(sess.avail[side], cat.key, prefix, sess.on[side])
            for _, g in ipairs(groups) do
                local k2 = key .. "/" .. g.key
                if node(ascii(g.key) .. " (" .. g.count .. ")", k2, depth) then
                    local p2 = {}
                    for i, v in ipairs(prefix) do p2[i] = v end
                    p2[#p2 + 1] = g.key
                    walk(cat, p2, k2, depth + 1)
                end
            end
            for _, it in ipairs(leaves) do leaf(it, depth) end
        end
        -- #656 FIND: type a name, a ship ID or a ware and the tree flattens to what matches (applied when you leave the box)
        local fr = t:addRow(true, {})
        -- text is a COMPLEX property in vanilla's helper (widgetPrototypes.editbox:setText), never a string in the table
        fr[1]:setColSpan(6):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Find - a name, an ID, a ware...", maxChars = 40 })
            :setText(pk.filter or "")
        fr[1].handlers.onEditBoxDeactivated = function(_, text)
            local f = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if f ~= (pk.filter or "") then pk.filter = (f ~= "") and f or nil; tbl.refresh() end
        end
        rows = rows + 1
        if pk.filter then
            local hits = A.NegFind(sess.avail[side], pk.filter, sess.on[side], 15)
            if #hits == 0 then
                t:addRow(false, {})[1]:setColSpan(6):createText("  Nothing matches.", { color = TOK.dim, fontsize = font(8) })
                rows = rows + 1
            end
            for _, it in ipairs(hits) do leaf(it, 1) end
        else
            -- #656 RECENT: the last things you put on any table, if they are on offer here
            local rec = A.NegRecentHere(sess.avail[side], sess.on[side])
            if #rec > 0 then
                t:addRow(false, {})[1]:setColSpan(6):createText("  Recent", { color = TOK.label, fontsize = font(8) })
                rows = rows + 1
                for _, it in ipairs(rec) do leaf(it, 1) end
            end
            for _, c in ipairs(CATS) do
                local g, l = A.NegGroups(sess.avail[side], c.key, {}, sess.on[side])
                local cnt = #l
                for _, x in ipairs(g) do cnt = cnt + x.count end
                if cnt > 0 and node(c.label .. " (" .. cnt .. ")", c.key, 1) then walk(c, {}, c.key, 2) end
            end
        end
    end
    local nr = t:addRow(false, {})
    if side == "them" then
        local c0 = ceilingFor(sess, 0)
        -- live 844: the screen said 'up to 37 400 000' while the check refused 1 500 000 for this table (cap = what they receive,
        -- unless desperate). With something of yours on the table, the line also says what THIS deal lets them pay - the same
        -- ceilingFor(sess, gain) the answer is checked against.
        local _, bD = view(sess)
        local cD = (c0 and bD and (tonumber(bD.gain) or 0) > 0) and ceilingFor(sess, bD.gain) or nil
        nr[1]:setColSpan(6):createText(c0 and ("Treasury: up to " .. M(c0) .. " Cr" .. ((cD and cD < c0) and (" - for this table, at most " .. M(cD) .. " Cr") or ""))
            or "Treasury: unknown", { color = TOK.label, fontsize = font(8), wordwrap = true })   -- live 845: the long form was cut at the column edge
    else
        nr[1]:setColSpan(6):createText("Your account: " .. M(sess.money or 0) .. " Cr", { color = TOK.label, fontsize = font(8) })
    end
    rows = rows + 1
    keepScroll("side|" .. tostring(side), t)   -- #92 the list keeps its place
    return rows
end

-- ---------------------------------------------------------------- #658 THE SHIPPING PANEL (SPEC-625 N2)
-- Ken: "who is making the transfer? ... is the buyer picking the cargo up? If so, what ship are they using and where are
-- they picking it up from? Is half coming from here and half coming from there? Where is the cargo going back to? Do you
-- need an escort? What ships are the escort? Are you paying the seller to transfer? ... Are you paying them for an escort?"
-- Every slot is a choice; the facts (jumps from their station, hostile space) come from Neg_route.
local shippingPanel
local function askRoutes(sess)
    sess.route = sess.route or {}
    sess.routeAsked = sess.routeAsked or {}
    for _, it in ipairs(br().NegCargoLines(sess)) do
        if not sess.routeAsked[it.station] and AddUITriggeredEvent then
            sess.routeAsked[it.station] = true
            pcall(function() AddUITriggeredEvent("ai_influence", "neg_route", { fac = tostring(sess.fac), src = tostring(it.station) }) end)
        end
    end
end

local function jumpsWord(j) return (j == nil) and "" or ((j < 0) and " - no route" or ((j == 0) and " - same sector" or (" - " .. j .. " jump" .. ((j == 1) and "" or "s")))) end

shippingPanel = function(frame, x, y, w, sess, tab)
    local A = br()
    askRoutes(sess)
    sess.ship = sess.ship or { escort = "none", mine = {} }
    local sh = sess.ship
    local editable = (sess.state == "open")
    -- #92 C1 (live 2026-10-27, still on 800): after ACCEPT THEIR TERMS every control here was dead, so the player could never
    -- name the freighter and CARRY stayed grey. What is YOURS to arrange - which of your freighters collects, where it takes
    -- the cargo, which of your warships escort it - does not change what either side gives, so it stays open once the terms
    -- are agreed and keeps their agreement (and a seal). What changes THEIR part - who carries it, another source, hiring
    -- their escort, a station they must fly to once named - still goes back to the table.
    local agreed = (sess.state == "agreed")
    local ownSide = editable or agreed
    local term = A.NegShipTerm(sess)
    local t = frame:addTable(9, { tabOrder = tab, x = x, y = y, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
    t:setColWidthPercent(1, 14)
    t:setColWidthPercent(2, 8)
    local function changed() sess.theirs = nil; tbl.refresh() end
    local function arranged() if agreed then tbl.refresh() else changed() end end   -- #92: your own logistics keep the terms
    local hr = t:addRow(true, {})
    hr[1]:setColSpan(7):createText("SHIPPING", { color = TOK.heading, fontsize = font(10) })
    hr[8]:setColSpan(2):createButton({ active = true }):setText("DONE", { halign = "center" })
    hr[8].handlers.onClick = function() sess.shipOpen = nil; tbl.refresh() end

    -- who carries it
    local wr = t:addRow(true, {})
    wr[1]:setColSpan(2):createText("Who carries it", { color = TOK.label, fontsize = font(9) })
    for _, o in ipairs({ { 3, "collect", "You collect" }, { 5, "deliver", "They deliver" } }) do
        wr[o[1]]:setColSpan(2):createButton({ active = editable, mouseOverText = (o[2] == "deliver") and "Their freighter loads it and flies it to your station - a run and a risk they price, or refuse. You pay on arrival." or "Your own freighter loads it at their station" })
            :setText(((term == o[2]) and "> " or "") .. o[3], { halign = "center", color = (term == o[2]) and TOK.good or nil })
        wr[o[1]].handlers.onClick = function() A.NegShipSync(sess, { deliver = (o[2] == "deliver") }); changed() end
    end
    local svc
    for _, it in ipairs(sess.avail.them or {}) do if it.id == "svc_deliver" then svc = it end end
    wr[7]:setColSpan(3):createText(svc and ("their cost: about " .. M(svc.base) .. " Cr") or "", { color = TOK.npc, fontsize = font(8), halign = "right" })

    -- each cargo line: where from, and (collecting) which of your ships
    for _, it in ipairs(A.NegCargoLines(sess)) do
        local pr = t:addRow(false, {})
        pr[1]:setColSpan(2):createText("Pick up at", { color = TOK.label, fontsize = font(9) })
        pr[3]:setColSpan(7):createText(ascii(M(it.qty) .. " " .. it.label .. " at " .. it.stationName .. " (" .. it.sector .. "), stock " .. M(it.stock))
            .. (it.nodock and "  - your ships may not dock there" or ""), { color = it.nodock and TOK.bad or TOK.value, fontsize = font(9), wordwrap = true })
        local others = A.NegOtherSources(sess, it)
        for i = 1, math.min(2, #others) do
            local o = others[i]
            local orow = t:addRow(true, {})
            orow[3]:setColSpan(7):createButton({ active = editable, mouseOverText = "Split the order: take some from here too" })
                :setText("+ also from " .. ascii(o.stationName .. " (" .. o.sector .. "), stock " .. M(o.stock)), { halign = "left", fontsize = font(8) })
            orow[3].handlers.onClick = function() sess.on.them[o.id] = true; o.qty = math.min(o.stock, it.qty); changed() end
        end
        if term == "collect" then
            local cands = A.NegCarriersFor(sess.carriers, it)
            local rt = (sess.route or {})[it.station] or {}
            local opts = {}
            for _, c in ipairs(cands) do
                local j = rt[c.id] and rt[c.id].j
                opts[#opts + 1] = { id = c.id, text = ascii(c.label) .. " " .. c.id .. " (" .. ascii(c.sector) .. ")" .. jumpsWord(j)
                    .. ((c.trips == 1) and " - one trip" or (" - " .. c.trips .. " trips, too small")), icon = "", displayremoveoption = false }
            end
            local has = #opts > 0
            if not has then opts = { { id = "none", text = "None of your freighters can carry it", icon = "", displayremoveoption = false } } end
            local cr = t:addRow(true, {})
            cr[1]:setColSpan(2):createText("Your ship", { color = TOK.label, fontsize = font(9) })
            local props = { height = Helper.standardButtonHeight, startOption = (has and sess.logi and sess.logi[it.id]) or "", active = has and ownSide }
            if not (has and sess.logi and sess.logi[it.id]) then props.textOverride = has and "+ Choose a freighter" or "None of your freighters can carry it" end
            cr[3]:setColSpan(7):createDropDown(opts, props):setTextProperties({ fontsize = font(8) })
            cr[3].handlers.onDropDownConfirmed = function(_, id) if id and id ~= "none" then sess.logi = sess.logi or {}; sess.logi[it.id] = id; arranged() end end
        end
    end

    -- where it goes
    local stations = A.NegYourStations(sess)
    local first = A.NegCargoLines(sess)[1]
    local rt1 = (first and (sess.route or {})[first.station]) or {}
    local dopts = {}
    if term == "collect" then dopts[1] = { id = "aboard", text = "Keep it aboard", icon = "", displayremoveoption = false } end
    for _, st in ipairs(stations) do
        local r = rt1[st.id]
        dopts[#dopts + 1] = { id = st.id, text = ascii(st.label .. " (" .. tostring(st.sector) .. ")") .. jumpsWord(r and r.j)
            .. ((r and r.hostile) and " - hostile space for them" or ""), icon = "", displayremoveoption = false }
    end
    local dr = t:addRow(true, {})
    dr[1]:setColSpan(2):createText((term == "deliver") and "Deliver to" or "Then", { color = TOK.label, fontsize = font(9) })
    if #dopts == 0 then
        dr[3]:setColSpan(7):createText("You have no station to deliver to.", { color = TOK.bad, fontsize = font(9) })
    else
        -- collecting, the destination is your own freighter's; delivering, it is their run - open after agreement only to name
        -- the station that was never named (the agreement cannot be carried without it), never to move it
        local destOpen = editable or (agreed and (term == "collect" or not sh.dest))
        local dp = { height = Helper.standardButtonHeight, startOption = sh.dest or ((term == "collect") and "aboard" or ""), active = destOpen }
        if term == "deliver" and not sh.dest then dp.textOverride = "+ Choose one of your stations" end
        dr[3]:setColSpan(7):createDropDown(dopts, dp):setTextProperties({ fontsize = font(8) })
        dr[3].handlers.onDropDownConfirmed = function(_, id) sh.dest = (id ~= "aboard") and id or nil; arranged() end
    end

    -- escort
    local er = t:addRow(true, {})
    er[1]:setColSpan(2):createText("Escort", { color = TOK.label, fontsize = font(9) })
    local escNow = sess.on.them.svc_escort and "theirs" or sh.escort or "none"
    for _, o in ipairs({ { 3, "none", "None" }, { 4, "mine", "Your ships" }, { 6, "theirs", "Hire theirs" } }) do
        local cell = er[o[1]]
        if o[1] ~= 3 then cell:setColSpan(2) end
        -- hiring theirs puts their service on the table (a term); none / your own ships is yours to choose after agreement
        local escOpen = editable or (agreed and escNow ~= "theirs" and o[2] ~= "theirs")
        cell:createButton({ active = escOpen }):setText(((escNow == o[2]) and "> " or "") .. o[3], { halign = "center", color = (escNow == o[2]) and TOK.good or nil })
        cell.handlers.onClick = function()
            sh.escort = o[2]
            -- agreed: no re-sync - it rebuilds their service lines and could re-price a delivery they already agreed
            if not agreed then A.NegShipSync(sess, { escort = (o[2] == "theirs") }) end
            if o[2] == "theirs" then changed() else arranged() end
        end
    end
    local esvc
    for _, it in ipairs(sess.avail.them or {}) do if it.id == "svc_escort" then esvc = it end end
    er[8]:setColSpan(2):createText(esvc and ("about " .. M(esvc.base) .. " Cr") or "", { color = TOK.npc, fontsize = font(8), halign = "right" })
    if escNow == "mine" then
        sh.mine = sh.mine or {}
        local mine = A.NegYourEscorts(sess)
        if #mine == 0 then
            t:addRow(false, {})[3]:setColSpan(7):createText("You have no free warships.", { color = TOK.dim, fontsize = font(8) })
        end
        local picked = 0
        for _ in pairs(sh.mine) do picked = picked + 1 end
        for i = 1, math.min(8, #mine) do
            local e = mine[i]
            local on = sh.mine[e.id]
            local mr = t:addRow(true, {})
            mr[3]:setColSpan(7):createButton({ active = ownSide and (on or picked < 3), mouseOverText = "Up to three escorts" })
                :setText((on and "[x] " or "[ ] ") .. ascii(e.label .. " " .. e.id), { halign = "left", fontsize = font(8), color = on and TOK.good or nil })
            mr[3].handlers.onClick = function() sh.mine[e.id] = (not on) or nil; arranged() end
        end
    end

    -- the arrangement in words, and what still stands in the way
    t:addRow(false, {})[1]:setColSpan(9):createText(ascii(A.NegShipSummary(sess)), { color = TOK.value, fontsize = font(9), wordwrap = true })
    local block = A.NegSignBlock(sess)
    if block then t:addRow(false, {})[1]:setColSpan(9):createText(ascii(block), { color = TOK.npc, fontsize = font(8), wordwrap = true }) end
end

function tbl.display()
    refreshHelper()
    if not Helper then log("display ABORT: Helper nil"); return end
    local A = br()
    local sess = A and A._neg
    pcall(captureScroll)   -- #92 before the frame is rebuilt: where each side list was scrolled to
    if tbl.frame then Helper.clearDataForRefresh(tbl, tbl.layer) end
    local vw, vh = Helper.viewWidth or 1920, Helper.viewHeight or 1080
    tbl.frame = Helper.createFrameHandle(tbl, { x = 0, y = 0, width = vw, height = vh, layer = tbl.layer, standardButtons = {}, blurBackground = true })
    local frame = tbl.frame
    local w = math.floor(vw * 0.84)
    local x = math.floor((vw - w) / 2)
    local y = math.floor(vh * 0.07)
    local tab = 0
    local function nextTab() tab = tab + 1; return tab end

    if not (sess and sess.avail) then
        local nt = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
        nt:addRow(false, {})[1]:createText((sess and sess.state == "loading") and "Laying out the table..." or "No negotiation is open.",
            { color = TOK.label, fontsize = font(10) })
        local bt = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y + Helper.scaleY(40), width = math.floor(w * 0.2), backgroundID = "solid", backgroundColor = TOK.panel })
        local brw = bt:addRow(true, {})
        brw[1]:createButton({ active = true }):setText("CLOSE", { halign = "center" })
        brw[1].handlers.onClick = function() tbl.close() end
        frame:display()
        return
    end

    A.NegShipSync(sess)   -- #658
    local items, b, tol, read = view(sess)
    -- header
    local ht = frame:addTable(2, { tabOrder = nextTab(), x = x, y = y, width = w, backgroundID = "solid", backgroundColor = TOK.header, highlightMode = "off" })
    ht:setColWidthPercent(1, 70)
    local hr = ht:addRow(false, {})
    hr[1]:createText("NEGOTIATION - " .. ascii(sess.who) .. ", " .. ascii(sess.fname), { color = TOK.heading, fontsize = font(12) })
    hr[2]:createText("Round " .. sess.round .. "  |  Patience " .. math.max(0, sess.patience - sess.round), { color = TOK.label, halign = "right", fontsize = font(9) })
    y = y + Helper.scaleY(40)

    local gap = math.floor(w * 0.012)
    local wl, wm = math.floor(w * 0.36), math.floor(w * 0.256)
    local rl = sideTable(frame, x, y, wl, "YOU GIVE", "you", sess, nextTab())
    local rr = sideTable(frame, x + wl + wm + 2 * gap, y, wl, "THEY GIVE", "them", sess, nextTab())

    -- the balance
    local mt = frame:addTable(4, { tabOrder = nextTab(), x = x + wl + gap, y = y, width = wm, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
    local mh = mt:addRow(false, {})
    mh[1]:setColSpan(4):createText("THE BALANCE", { color = TOK.heading, fontsize = font(11), halign = "center" })
    local line = A.NegReadLine(b, read)
    local tone = read.legalAccept and TOK.good or ((read.gap > -0.15) and TOK.npc or TOK.bad)
    mt:addRow(false, {})[1]:setColSpan(4):createText(ascii(line), { color = tone, fontsize = font(10), wordwrap = true })
    local pct = math.floor(b.pct * 100 + 0.5)
    local fill = math.max(0, math.min(20, 10 + math.floor(b.pct * 20 + 0.5)))
    local meter = "[" .. string.rep("=", fill) .. "|" .. string.rep(".", 20 - fill) .. "]"
    -- #653 words, not numbers: the bar shows the lean, the words say it, and the room is read - never a percentage
    mt:addRow(false, {})[1]:setColSpan(4):createText(meter .. "  " .. A.NegLeanWords(b.pct),
        { color = TOK.value, fontsize = font(9), halign = "center" })
    mt:addRow(false, {})[1]:setColSpan(4):createText(A.NegMoodWords(read),
        { color = TOK.accent, fontsize = font(9), halign = "center" })
    -- #654 FAIR PRICE: a price a trader could live with - a margin your way, scaled by their greed; they may still haggle
    local evr = mt:addRow(true, {})
    evr[1]:setColSpan(4):createButton({ active = sess.state == "open", mouseOverText = "Name a price they could live with - they may still haggle" })
        :setText("FAIR PRICE", { halign = "center" })
    evr[1].handlers.onClick = function()
        local _, b0 = view(sess)
        local c = A.NegFairPrice(sess, ceilingFor(sess, b0.gain))
        sess.credits.you, sess.credits.them = c.you, c.them
        sess.theirs = nil
        tbl.refresh()
    end
    local ah = mt:addRow(false, {})
    local bArm = (not sess.argued) and sess.bribeArm and bribeArmed(sess, sess.bribeArm.cost, nowReal()) and sess.bribeArm or nil   -- the payment law
    ah[1]:setColSpan(4):createText(sess.argued and (string.upper(sess.argued) .. ": " .. (LANDED[tostring(sess.argueTier)] or ""))
        or (bArm and ascii("PRESS BRIBE AGAIN TO PAY " .. M(bArm.cost) .. " CR TO " .. tostring(sess.who) .. ", " .. tostring((A.FacDisplay and A.FacDisplay(sess.fname, sess.fac)) or sess.fname or "their realm")))
        or "ARGUMENTS",
        { color = TOK.heading, fontsize = font(8) })
    local ar = mt:addRow(true, {})
    for i, a in ipairs(ARGS) do
        local c = argChance(sess, a.id)
        local bcost = 0
        if a.id == "bribe" then bcost = A.NegBribeCost(b.gain, b.loss) end   -- #649 a bribe has a price
        local afford = (a.id ~= "bribe") or (bcost > 0 and (tonumber(sess.money) or 0) >= bcost)
        local armedB = (a.id == "bribe") and bArm ~= nil and bArm.cost == bcost
        ar[i]:createButton({ active = (sess.state == "open" and not sess.argued and afford),
                             mouseOverText = a.label .. ": " .. band(c) .. ((a.id == "bribe") and ((bcost > 0) and (" - " .. M(bcost) .. " Cr to " .. ascii(sess.who)
                                 .. ", paid only if taken" .. (armedB and " - press again to pay" or " - press twice to pay")) or " - nothing on the table to bribe for") or "") })
            :setText((a.id == "bribe" and bcost > 0) and (armedB and ("PAY " .. M(bcost) .. "?") or ("BRIBE " .. M(bcost))) or a.label, { halign = "center", fontsize = font(7) })
        ar[i].handlers.onClick = function() argue(a.id) end
    end
    local bandRow = mt:addRow(false, {})
    for i, a in ipairs(ARGS) do bandRow[i]:createText(band(argChance(sess, a.id)), { color = TOK.label, fontsize = font(7), halign = "center" }) end

    -- the conversation
    -- #92 C2: one fixed start - the side lists scroll inside SIDE_ROWS (the middle column's nine rows fit it: live 812 its
    -- argument chances overlapped the conversation header when the sides were short)
    local rows = SIDE_ROWS
    local cy = y + Helper.scaleY(31) * rows + Helper.scaleY(14)
    if sess.shipOpen and #A.NegCargoLines(sess) > 0 then
        shippingPanel(frame, x, cy, w, sess, nextTab())
        frame:display()
        return
    end
    sess.shipOpen = nil
    local ct = frame:addTable(9, { tabOrder = nextTab(), x = x, y = cy, width = w, backgroundID = "solid", backgroundColor = TOK.panel, highlightMode = "off" })
    ct:setColWidthPercent(1, 14)
    local ch = ct:addRow(false, {})
    -- F1 (Ken 2026-10-27) who signs here: their representative, their council's seal - or nobody at this table (aic_negsign.lua)
    ch[1]:setColSpan(9):createText("CONVERSATION" .. (A.NegSignerLine and ("   -   " .. ascii(A.NegSignerLine(sess))) or ""), { color = TOK.heading, fontsize = font(10) })
    local talk = sess.talk or {}
    local from = math.max(1, #talk - 3)   -- #92 (live 813): the last four lines, so PROPOSE / WALK AWAY stay above the wheel's hit frame
    if #talk == 0 then
        ct:addRow(false, {})[1]:setColSpan(9):createText(ascii(sess.who) .. " waits for your offer.", { color = TOK.dim, fontsize = font(9) })
    end
    for i = from, #talk do
        local l = talk[i]
        local rw = ct:addRow(false, {})
        local mine = (l.who == "You")
        -- #108: a RECORD line is the game's own note (a round not counted, patience run out, an answer read as acceptance) - not speech
        rw[1]:createText(l.rec and "RECORD" or ascii(l.who), { color = l.rec and TOK.label or (mine and TOK.good or TOK.npc), fontsize = font(9) })
        rw[2]:setColSpan(8):createText(ascii(l.text), { color = l.rec and TOK.label or TOK.value, fontsize = font(9), wordwrap = true })
    end
    if sess.state == "waiting" then
        local rw = ct:addRow(false, {})
        rw[1]:createText(ascii(sess.who), { color = TOK.npc, fontsize = font(9) })
        rw[2]:setColSpan(8):createText("...", { color = TOK.label, fontsize = font(9) })
    end
    -- #658 SHIPPING (Ken: "it needs to open up an additional UI element ... who is doing the transferring"): one line on
    -- the table says how the cargo travels; ARRANGE SHIPPING opens the panel where every slot is chosen.
    if #A.NegCargoLines(sess) > 0 then
        ct:addRow(false, {})[1]:setColSpan(9):createText("SHIPPING", { color = TOK.heading, fontsize = font(10) })
        local sr0 = ct:addRow(true, {})
        sr0[1]:setColSpan(4):createText(ascii(A.NegShipSummary(sess)), { color = TOK.value, fontsize = font(8), wordwrap = true })
        sr0[5]:setColSpan(2):createButton({ active = sess.state == "open" or sess.state == "agreed" }):setText("ARRANGE SHIPPING", { halign = "center" })
        sr0[5].handlers.onClick = function() sess.shipOpen = true; tbl.refresh() end
    end
    -- N1c (#636): agreed -> the agreement (design 1e) -> SIGN AND TRANSFER -> the engine's answer
    if sess.state == "agreed" or sess.state == "signing" or sess.state == "signed" or sess.state == "carried" then
        local ag = A.NegAgreement(sess)
        -- #92 (live 813): the agreement and what changes ran SIGN AND TRANSFER / BACK TO THE TABLE down to 0.91 of the height, under
        -- the conversation wheel's hit frame (#143's trap) - BACK took no click. The action row now comes FIRST, under the shipping
        -- line; the terms follow below it (text only, which the wheel cannot swallow).
        local sr = ct:addRow(true, {})
        local block = A.NegSignBlock(sess)
        -- #711 (GH #51, the #667 gap) re-checked at execution: a deal over their trust rung cannot be signed, whichever
        -- route agreed it (an accepted counter included)
        if not block then
            local r0 = view(sess)
            if r0 and r0.overTrust then block = "More than they will put their name to with you yet - make it smaller." end
        end
        -- F1 (Ken 2026-10-27: officers never spend - only the player, a governor or a faction council decides) only their
        -- representative, or their council's seal on these terms, signs; anyone else CARRIES them to the council and no money
        -- moves (aic_negsign.lua). Without that file: SIGN as before, and MD Neg_settle refuses anyone who is not a signer.
        local canSign = true
        if A.NegCanSign then canSign = A.NegCanSign(sess) end
        -- councils OFF, or a realm that keeps no council: nobody here can carry them - only their representative signs (told why)
        if not canSign and not block and A.NegCouncilCanAnswer then
            local okC, whyC = A.NegCouncilCanAnswer(sess.fac)
            if not okC then block = ascii(A.NegNoCouncilLine(sess, whyC)) end
        end
        -- the payment law: a council-sealed table (restored, not set up in this sitting) signs on the SECOND press
        local sArm = canSign and A.NegSignArmed and A.NegSignArmed(sess, nowReal()) or false
        local sLabel = (sess.state == "signing" and "SIGNING...") or (sess.state == "signed" and "SIGNED") or (sess.state == "carried" and "CARRIED")
            or (sArm and "PRESS AGAIN TO SIGN") or (canSign and "SIGN AND TRANSFER") or "CARRY IT TO THEIR COUNCIL"
        sr[1]:setColSpan(4):createButton({ active = sess.state == "agreed" and not block, mouseOverText = block
                or ((not canSign) and A.NegCarryOver and ascii(A.NegCarryOver(sess)))
                or (sArm and ascii(A.NegSignArmWords(sess))) or nil })
            :setText(sLabel, { halign = "center" })
        sr[1].handlers.onClick = function()
            if sess.state ~= "agreed" or A.NegSignBlock(sess) then return end
            local r2, b2 = view(sess)
            if r2 and r2.overTrust then log("AIC NEG signing REFUSED - over their trust rung") return end   -- #711
            local can, by = true, "rep"
            if A.NegCanSign then can, by = A.NegCanSign(sess) end
            if not can then
                local okc, why = false, "nobody here can carry it"
                if A.NegCarry then okc, why = A.NegCarry(sess) end
                if okc then sess.signedOk = true else sess.result, sess.signedOk = { "Not carried: " .. tostring(why) .. "." }, false end
                log("AIC NEG " .. tostring(sess.fac) .. " terms " .. (okc and "CARRIED to the council" or ("NOT carried - " .. tostring(why))) .. " by " .. tostring(sess.who)
                    .. " (" .. tostring(sess.role or "no post") .. ")")
                tbl.refresh()
                return
            end
            -- the payment law (a sealed table): the first press only names what changes hands (aic_negsign NegSignPress)
            if A.NegSignPress and not A.NegSignPress(sess, nowReal()) then
                log("AIC NEG sealed terms [" .. tostring(sess.sealed) .. "] SIGN ARMED - a second press within " .. tostring(A.NEGSIGN and A.NEGSIGN.ARM_S)
                    .. " s signs: " .. tostring(A.NegSignArmWords and A.NegSignArmWords(sess)))
                tbl.refresh()
                return
            end
            local ev = A.NegSettlePayload(sess, b2.pct)
            ev.auth = by   -- F1 who signs: "rep" (MD reads the representative itself) or "council" (MD holds the seal)
            if by == "council" then ev.seal = tostring(sess.sealed) end
            sess.signPct = b2.pct
            sess.state = "signing"
            log("AIC NEG signing with " .. tostring(sess.fac) .. ": you give " .. ev.na .. " ship(s) + " .. ev.crp .. " Cr, they give " .. ev.nb .. " ship(s) + " .. ev.crf .. " Cr, rel " .. ev.rel)
            pcall(function() AddUITriggeredEvent("ai_influence", "neg_settle", ev) end)
            tbl.refresh()
        end
        sr[5]:setColSpan(2):createButton({ active = sess.state ~= "signing" }):setText((sess.state == "signed" or sess.state == "carried") and "LEAVE" or "BACK TO THE TABLE", { halign = "center" })
        sr[5].handlers.onClick = function()
            if sess.state == "signed" or sess.state == "carried" then
                A._neg = nil; tbl.close()
            else
                sess.state = (sess.round >= sess.patience) and "ended" or "open"; sess.result = nil; sess.sealed = nil; sess.signArm = nil; tbl.refresh()
            end
        end
        if sArm then
            ct:addRow(false, {})[1]:setColSpan(9):createText(ascii(A.NegSignArmWords(sess)), { color = TOK.heading, fontsize = font(9), wordwrap = true })
        end
        for _, l in ipairs(sess.result or {}) do
            ct:addRow(false, {})[1]:setColSpan(9):createText(ascii(l), { color = sess.signedOk and TOK.good or TOK.bad, fontsize = font(9), wordwrap = true })
        end
        ct:addRow(false, {})[1]:setColSpan(9):createText("THE AGREEMENT", { color = TOK.heading, fontsize = font(10) })
        for _, c in ipairs(ag.clauses) do
            local rw = ct:addRow(false, {})
            rw[1]:createText(c.n, { color = TOK.accent, fontsize = font(9) })
            rw[2]:setColSpan(8):createText(ascii(c.text) .. (c.note and ("  -  " .. ascii(c.note)) or ""), { color = TOK.value, fontsize = font(9), wordwrap = true })
        end
        ct:addRow(false, {})[1]:setColSpan(9):createText("WHAT CHANGES IN YOUR SAVE", { color = TOK.heading, fontsize = font(9) })
        for _, d in ipairs(ag.diff) do
            local rw = ct:addRow(false, {})
            rw[1]:setColSpan(3):createText(ascii(d.label), { color = TOK.label, fontsize = font(9) })
            rw[4]:setColSpan(6):createText(ascii(d.value), { color = (d.tone == "good" and TOK.good) or (d.tone == "bad" and TOK.bad) or TOK.dim,
                fontsize = font(9), wordwrap = true })
        end
        frame:display()
        return
    end
    local er = ct:addRow(true, {})
    er[1]:setColSpan(4):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Say something with your offer...", maxChars = 500,
                                         selectTextOnActivation = true, active = sess.state == "open" })
    er[1].handlers.onTextChanged = function(_, text, tc) if text ~= nil then sess.words = text end end   -- 898: X4 passes no third argument
    er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
        -- never propose from here: X4 reports a click elsewhere on the table as "confirmed" too (live #634e: removing a
        -- ship sent a half-built offer). Only PROPOSE sends.
        if tc and text ~= nil then sess.words = text end
    end
    er[5]:setColSpan(2):createButton({ active = sess.state == "open" }):setText("PROPOSE", { halign = "center" })
    -- the click lands BEFORE the speak line hands over its text (live #634d: the typed words were lost, "Here is my
    -- offer." was sent); propose on the next frame, after the edit box has committed
    er[5].handlers.onClick = function() tbl._proposeNext = true end
    local brw = ct:addRow(true, {})
    -- #108 (UI-16): the player's first edit used to wipe their counter for good. Their last counter is kept (Gemini's
    -- NegApplyCounter snapshot, cdc09641); while the table is no longer theirs, this slot (ACCEPT cannot be pressed then) reads
    -- RESTORE THEIR TERMS and puts it back as they made it - then ACCEPT THEIR TERMS again. Columns 7-9 stay clear (NPC video).
    local canRestore = sess.state == "open" and not sess.theirs and type(sess.lastCounter) == "table" and A.NegRestoreCounter ~= nil
    brw[1]:setColSpan(4):createButton({ active = sess.state == "open" and sess.theirs == true or canRestore,   -- (and binds first)
                                        mouseOverText = canRestore and "You changed their offer - this puts it back on the table as they made it."
                                            or ((not sess.theirs) and "They have not made an offer on this table." or nil) })
        :setText(canRestore and "RESTORE THEIR TERMS" or "ACCEPT THEIR TERMS", { halign = "center" })
    brw[1].handlers.onClick = function()
        if canRestore then
            if A.NegRestoreCounter(sess) then
                log("AIC NEG their last counter restored to the table (round " .. tostring(sess.round) .. ")")
                tbl.refresh()
            end
            return
        end
        if not (sess.state == "open" and sess.theirs) then return end
        sess.talk[#sess.talk + 1] = { who = "You", text = "Agreed." }
        sess.state = "agreed"
        log("AIC NEG " .. tostring(sess.fac) .. " the player accepted their terms (round " .. sess.round .. ")")
        tbl.refresh()
    end
    brw[5]:setColSpan(2):createButton({ active = true }):setText(sess.state == "ended" and "LEAVE" or "WALK AWAY", { halign = "center" })
    brw[5].handlers.onClick = function()
        log("AIC NEG closed by the player in state " .. tostring(sess.state) .. " after " .. sess.round .. " round(s)")
        A._neg = nil
        tbl.close()
    end
    frame:display()
end

tbl.updateInterval = 0.1
function tbl.onUpdate()
    local sB = br() and br()._neg
    if sB and sB.bribeArm and not bribeArmed(sB, sB.bribeArm.cost, nowReal()) then
        sB.bribeArm = nil   -- the payment law: the arm lapsed - the button reads BRIBE again, the next press names it again
        tbl._refresh = true
    end
    -- F1 a sealed table's SIGN arm lapses the same way: the button reads SIGN AND TRANSFER again (aic_negsign NegSignArmed)
    if sB and sB.signArm and br().NegSignArmed and not br().NegSignArmed(sB, nowReal()) then
        sB.signArm = nil
        tbl._refresh = true
    end
    if tbl._proposeNext and tbl.active then tbl._proposeNext = nil; propose(); return end
    if tbl._refresh and tbl.active then tbl._refresh = nil; tbl.display() end
end
function tbl.refresh() tbl._refresh = true end

function tbl.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, mm in ipairs(_G.Menus) do if mm.name == tbl.name then _G.Menus[i] = tbl; found = true; break end end
    if not found then table.insert(_G.Menus, tbl) end
    if Helper and Helper.registerMenu and not tbl._registered then
        local ok = pcall(Helper.registerMenu, tbl); tbl._registered = ok
    end
    return tbl._registered == true
end
function tbl.open()
    tbl._openRequested = true
    tbl.ensureRegistered()
    if OpenMenu then OpenMenu(tbl.name, nil, nil, true) elseif tbl.onShowMenu then tbl.onShowMenu() end
end
function tbl.onShowMenu()
    refreshHelper()
    if not tbl._openRequested then
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, tbl) end
        tbl.cleanup()
        return
    end
    tbl._openRequested = false
    tbl.active = true
    tbl.display()
end
function tbl.showMenuCallback() tbl.onShowMenu() end
function tbl.onCloseElement() tbl.close() end
function tbl.cleanup() tbl.active = false; tbl.frame = nil end
-- NEG-ESC-1 (live 837, 2026-11-25): a table opened from a chat (comm or DOSSIER NEGOTIATE) and left with WALK AWAY
-- went out through closeMenuAndReturn - at the conversation's top level that is g_finish, which never closed: no chat on
-- screen and Escape dead until another chat was ended. Like the hub and the 1e sheet (#853d), go back to the chat.
function tbl.close()
    tbl.cleanup()
    local over, A = tbl.overComm, br()
    tbl.overComm = nil
    if over and A and A.LeaveConvSurface then A.LeaveConvSurface(tbl)
    elseif Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, tbl) end
end

-- ---------------------------------------------------------------- opening (glue)
-- AI_Influence.NegOpen(fac, who, seed): ask MD for what each side could put up; the table opens when it answers.
local function card(seed, cb)
    local A = br()
    if not (seed and seed ~= "" and A.LoadCard) then return cb({}) end
    A.LoadCard("npc" .. string.gsub(tostring(seed), "%-", "m"), function(c) cb(type(c) == "table" and c or {}) end)
end

function AIC_NegOpen(fac, who, seed, ctx)
    local A = br()
    fac = tostring(fac or "")
    if fac == "" or fac == "player" or not AddUITriggeredEvent then return false end
    -- F1 ctx = the conversation it was opened from: his post decides whether he can sign (aic_negsign.lua NegRoleFor)
    local role = A.NegRoleFor and A.NegRoleFor(fac, ctx) or nil
    local fem = (type(ctx) == "table" and (ctx.npc_female == 1 or ctx.npc_female == "1" or ctx.npc_female == true)) or nil
    A._neg = { fac = fac, who = (who and who ~= "") and who or "their envoy", seed = seed, state = "loading", role = role, female = fem }
    -- conv = 1: opened from a conversation - MD records WHO the table is with (Neg_open); only that person can sign as the rep
    pcall(function() AddUITriggeredEvent("ai_influence", "neg_open", { fac = fac, conv = (type(ctx) == "table") and 1 or 0 }) end)
    log("AIC NEG opening with " .. fac .. " (" .. tostring(who) .. ", " .. tostring(role or "no post") .. ")")
    tbl.overComm = (type(ctx) == "table") or nil   -- NEG-ESC-1: opened from a chat - leaving goes back to it
    tbl.open()
    return true
end

local function onNegItems(_, param)
    local A = br()
    local sess = A._neg
    local it = A.NegParseItems(param)
    if not (sess and it and it.fac == sess.fac) then return end
    card(sess.seed, function(c)
        local traits = (type(c.dnd) == "table") and c.dnd or {}
        sess.card = { trust = tonumber(c.trust) or 0, bond = tonumber(c.bond) or 0, resent = tonumber(c.resent) or 0, fear = tonumber(c.fear) or 0,
                      greed = traits.greed or 5, duty = traits.duty or 5, nerve = traits.nerve or 5, suspicion = traits.suspicion or 5, deceits = c.deceits }
        sess.persona = c.persona
        sess.fname = (A.FactionName and A.FactionName(sess.fac)) or sess.fac
        local pic = A._strat and A._strat[sess.fac]
        sess.view = A.NegView(pic, A._strat)
        sess.rel = pic and pic.relp or 0
        local svc = A._service and A._service.fac and A._service.fac[sess.fac]
        sess.done, sess.failed = svc and svc.completed or 0, svc and svc.failed or 0
        local gouged = 0
        for _, d in ipairs((A._warDeals or {})[sess.fac] or {}) do
            if (tonumber(d.value) or 0) > 0 and (tonumber(d.price) or 0) > 1.2 * tonumber(d.value) then gouged = gouged + 1 end
        end
        sess.gouged = gouged
        sess.avail = { you = it.you, them = it.them }
        sess.carriers = it.carriers or {}   -- #647 your ships that could carry wares
        sess.war = it.war                  -- #658 at war with you: no cargo
        sess.ship, sess.route, sess.routeAsked, sess.shipOpen = { escort = "none", mine = {} }, {}, {}, nil
        sess.on = { you = {}, them = {} }
        sess.credits = { you = 0, them = 0 }
        sess.money, sess.acct = it.money, it.acct
        sess.round = 0
        sess.patience = A.NegPatience({ greed = sess.card.greed, nerve = sess.card.nerve })
        sess.state = "open"
        log("AIC NEG table open with " .. sess.fac .. ": you " .. #it.you .. " ship(s), they " .. #it.them .. "; patience " .. sess.patience
            .. "; view atWar=" .. tostring(sess.view.atWar) .. " need=" .. tostring(sess.view.need) .. " desperate=" .. tostring(sess.view.desperate))
        -- F1 terms their council sealed come back to the table, agreed (or he hears they are still before it)
        if A.NegSealRestore then
            local okr, er = pcall(A.NegSealRestore, sess, param)
            if not okr then log("AIC NEG sealed terms could not be restored: " .. tostring(er)) end
        end
        tbl.refresh()
    end)
end

-- the engine's answer to SIGN AND TRANSFER (Neg_settle)
local function onNegSettled(_, param)
    local A = br()
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    local sess = A._neg
    local lines, ok = A.NegSettleLines(p)
    log("AIC NEG settled with " .. tostring(p.fac) .. ": done=" .. tostring(p.done) .. " paid=" .. tostring(p.paid) .. " gave=[" .. tostring(p.gave)
        .. "] got=[" .. tostring(p.got) .. "] bad=[" .. tostring(p.bad) .. "]")
    -- the faction's reserve moves with the money that actually moved (law 4a: the ledger only, never faction.money)
    if ok and A.TreasuryMove then
        local paid = math.floor(tonumber(p.paid) or 0)
        if paid > 0 then pcall(A.TreasuryMove, p.fac, "player", paid, "a signed agreement")
        elseif paid < 0 then pcall(A.TreasuryMove, "player", p.fac, -paid, "a signed agreement") end
        local refp, reff = math.floor(tonumber(p.refp) or 0), math.floor(tonumber(p.reff) or 0)
        if refp > 0 then pcall(A.TreasuryMove, "player", p.fac, refp, "a refund") end
        if reff > 0 then pcall(A.TreasuryMove, p.fac, "player", reff, "a refund") end
    end
    -- the counterpart remembers the deal (its card), and a sale counts toward "gouged" like a war sale
    if ok and sess and sess.seed and A.LoadCard and A.AddCardFact then
        local tok = "npc" .. string.gsub(tostring(sess.seed), "%-", "m")
        local fact = "We SIGNED an agreement with the player at the table: " .. table.concat(lines, " ")
        if tostring(p.gave or "") ~= "" and sess.hull then   -- #668 what we decided to do with their hulls, and why
            fact = fact .. " Their hull(s): we " .. (sess.hull == "strip" and "break them up for materials" or "put them into our service")
                .. (((sess.hullWhy or "") ~= "") and (" - " .. sess.hullWhy) or "") .. "."
        end
        A.LoadCard(tok, function(c)
            c = (type(c) == "table") and c or (A.NewCard and A.NewCard() or {})
            pcall(A.AddCardFact, c, fact:sub(1, 420), "game_observed", 10, "relationship")
            if A.StoreCard then A.StoreCard(tok, c) end
        end)
    end
    if ok and A.WarRecordDeal and tostring(p.gave or "") ~= "" and (tonumber(p.paid) or 0) > 0 then
        local value = 0
        if sess then for _, it in ipairs(sess.avail.you or {}) do if sess.on.you[it.id] then value = value + (A.NegItemValue(it, sess.view)) end end end
        pcall(A.WarRecordDeal, p.fac, { kind = "bought", ids = (tostring(p.gave):gsub(";%s*$", "")), price = tonumber(p.paid) or 0, value = value,
                                         st = math.floor((tonumber(p.rel) or 0) * 100) })
    end
    if ok and sess and sess.fac == p.fac then
        -- #637 a squeezed deal leaves resentment at once; #709 a fair one earns "kept word" only when it is carried out
        local legs = A.NegCargoLegs and A.NegCargoLegs(p.got) or 0
        local mark = A.NegAfterDeal(sess.signPct, legs, p.bad)
        if mark then markCard(sess, mark) end
        if legs > 0 and tostring(p.bad or "") == "" and (tonumber(sess.signPct) or 0) >= 0 and sess.seed and A.NegKeptOpen then
            A.NegKeptOpen(p.fac, sess.seed, sess.signPct, legs)
        end
    end
    -- F1 a council's seal MD spent (it names it: seal=) is spent here too - whether or not that table is still open
    local spent = p.seal
    if spent == nil and ok and sess and sess.fac == p.fac then spent = sess.sealed end   -- an MD that does not name it yet
    if tostring(spent or "") ~= "" and A.NegCarryDone then pcall(A.NegCarryDone, p.fac, spent) end
    if sess and sess.fac == p.fac then
        if ok then sess.money = math.floor((tonumber(sess.money) or 0) + (tonumber(p.paid) or 0) - (tonumber(p.refp) or 0) + (tonumber(p.reff) or 0)) end
        sess.result, sess.signedOk = lines, ok
        sess.state = ok and "signed" or "agreed"
        tbl.refresh()
    end
end

-- #709 deals whose "kept word" waits on cargo: { fac, seed, pct, legs, ended, got (delivered legs), lapsed }, oldest first.
-- Persisted (a reload must neither pay twice nor forget). A leg end is matched to the oldest open deal with that faction.
local KEPT_TOKEN = "aic_negkept"
local function keptSave()
    local A = br()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list = 1, A._negKept or {}
    A.StoreCard(KEPT_TOKEN, c)
end
local function keptEnsure(after)
    local A = br()
    if A._negKept ~= nil then if after then after() end return end
    if not A.LoadCard then A._negKept = {}; if after then after() end return end
    A.LoadCard(KEPT_TOKEN, function(card)
        A._negKept = (type(card) == "table" and type(card.list) == "table") and card.list or (A._negKept or {})
        if after then after() end
    end)
end
function AI_Influence.NegKeptOpen(fac, seed, pct, legs)
    keptEnsure(function()
        local A = br()
        table.insert(A._negKept, { fac = tostring(fac), seed = tostring(seed), pct = tonumber(pct) or 0, legs = legs, ended = 0, got = 0, lapsed = 0 })
        while #A._negKept > 20 do table.remove(A._negKept, 1) end
        keptSave()
        log("AIC NEG kept-word deferred for " .. tostring(fac) .. ": " .. tostring(legs) .. " cargo leg(s) still owed")
    end)
end
-- one leg ended: state done|lapsed|lost|nostock, delivered/of quantities, whoCollects = "player" (reserved) or "them"
function AI_Influence.NegKeptLeg(fac, state, delivered, of, whoCollects)
    keptEnsure(function()
        local A = br()
        local d
        for _, x in ipairs(A._negKept) do if x.fac == tostring(fac) and x.ended < x.legs then d = x break end end
        if not d then return end
        d.ended = d.ended + 1
        local q, o = tonumber(delivered) or 0, tonumber(of) or 0
        if o > 0 and q > 0 then d.got = d.got + math.min(1, q / o) end
        if state == "lapsed" and whoCollects == "player" and q <= 0 then d.lapsed = d.lapsed + 1 end
        if d.ended >= d.legs then
            local mark = A.NegKeptWord(d.pct, d.got, d.legs, d.lapsed)
            for i, x in ipairs(A._negKept) do if x == d then table.remove(A._negKept, i) break end end
            if mark and A.WithCard and A.NegApplyMark then
                A.WithCard("npc" .. d.seed:gsub("%-", "m"), function(c)
                    A.NegApplyMark(c, mark)
                    if mark.fact and A.AddCardFact then pcall(A.AddCardFact, c, mark.fact, "game_observed", 12, "relationship") end
                end)
            end
            log("AIC NEG kept-word settled with " .. tostring(fac) .. ": delivered " .. string.format("%.2f", d.got) .. " of " .. d.legs
                .. " leg(s), player-lapsed " .. d.lapsed .. " -> " .. (mark and ("trust " .. tostring(mark.trust)) or "no mark"))
        end
        keptSave()
    end)
end

-- #650 a reserved cargo deal ended (Ware_deals_watch): the faction's ledger moves with what was REALLY taken, once
local function onNegCargo(_, param)
    local A = br()
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    local taken, price = math.floor(tonumber(p.taken) or 0), math.floor(tonumber(p.price) or 0)
    log("AIC NEG cargo " .. tostring(p.state) .. " with " .. tostring(p.fac) .. ": " .. taken .. " of " .. tostring(p.of) .. " " .. tostring(p.ware)
        .. " at " .. tostring(p.station) .. " by " .. tostring(p.ship) .. ", " .. price .. " Cr each")
    -- Ken 2026-10-27 (conservation): your ship BOUGHT these at their station (SingleBuy on a player-only sell offer at the agreed
    -- price), so the ENGINE already moved what you paid into that station's own account - it has landed. The mod reserve does
    -- not move as well: crediting it too made money from nothing (and debiting it, as before, was the inverted move).
    if taken > 0 and price > 0 then
        log("AIC NEG cargo paid " .. (taken * price) .. " Cr into " .. tostring(p.station) .. "'s account (the engine's trade) - " .. tostring(p.fac) .. "'s reserve unchanged")
    end
    pcall(AI_Influence.NegKeptLeg, p.fac, tostring(p.state or ""), taken, tonumber(p.of) or 0, "player")   -- #709
    pcall(AI_Influence.NegDealsRequest, true)   -- #661 the hub's open deals
end

-- #658 Neg_route: id~jumps~hostile^ for your ships and stations, from one of their source stations
local function onNegRoute(_, param)
    local A = br()
    local sess = A._neg
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    if not (sess and p.fac == sess.fac and p.src) then return end
    local r = {}
    for rec in tostring(p.r or ""):gmatch("([^%^]+)") do
        local id, j, h = rec:match("^([^~]+)~(-?%d+)~(%d)$")
        if id then r[id] = { j = tonumber(j), hostile = (h == "1") } end
    end
    sess.route = sess.route or {}
    sess.route[p.src] = r
    A.NegShipSync(sess)
    tbl.refresh()
end

-- #658 (Forge md_lua.missing_register, open since #649) the engine's read-back of a bribe: what was REALLY taken. The table
-- had deducted it on trust; a bribe the engine could not take is given back on screen and said at the table.
local function onNegBribeDone(_, param)
    local A = br()
    local sess = A._neg
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    if not (sess and p.fac == sess.fac) then return end
    local amt, paid = math.floor(tonumber(p.amt) or 0), math.floor(tonumber(p.paid) or 0)
    log("AIC NEG bribe read back: asked " .. amt .. ", paid " .. paid)
    if paid < amt then
        sess.money = (tonumber(sess.money) or 0) + (amt - paid)
        sess.bribed = math.max(0, (sess.bribed or 0) - (amt - paid))
        sess.talk = sess.talk or {}
        sess.talk[#sess.talk + 1] = { who = sess.who, text = "(The credits never reached them - the bribe was not paid.)" }
        tbl.refresh()
    end
end

-- #659 N2b a delivery by their freighter ended (Deliveries_watch): the faction's ledger moves with what you REALLY paid
local function onNegDelivery(_, param)
    local A = br()
    local p = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    local paid = math.floor(tonumber(p.paid) or 0)
    log("AIC NEG delivery " .. tostring(p.state) .. " from " .. tostring(p.fac) .. ": " .. tostring(p.got) .. " of " .. tostring(p.of) .. " " .. tostring(p.ware)
        .. " to " .. tostring(p.dest) .. " by " .. tostring(p.ship) .. ", paid " .. paid .. " Cr")
    -- Ken 2026-10-27 (conservation): what you paid lands in THEIR treasury - credited once by the payment's id through
    -- AIChat.pay_credit (Deliveries_watch -> Pay_credit -> AI_Influence.PayCredit). This line used to debit their reserve
    -- (TreasuryMove(p.fac, "player")) for money you paid them - inverted, and a second move if both ran.
    pcall(AI_Influence.NegKeptLeg, p.fac, tostring(p.state or ""), tonumber(p.got) or 0, tonumber(p.of) or 0, "them")   -- #709
    pcall(AI_Influence.NegDealsRequest, true)   -- #661 the hub's open deals
end

-- #661 the open deals, for the hub's FLEET tab: asked when the tab draws (at most every 15 s), and again after any deal ends
function AI_Influence.NegDealsRequest(force)
    local A = br()
    local now = (rawget(_G, "getElapsedTime") and getElapsedTime()) or 0
    if not force and A._negDealsAt and now - A._negDealsAt < 15 then return end
    A._negDealsAt = now
    if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "neg_deals") end) end   -- GEMINI UI-EVENT-2ARG-1 (#200)
end
local function onNegDeals(_, param)
    local A = br()
    A._negDeals = A.NegDealsParse(param)
    local hubMenu = rawget(_G, "AIC_Hub_Menu")
    if hubMenu and hubMenu.active and hubMenu.refresh then pcall(hubMenu.refresh) end
end
if RegisterEvent then RegisterEvent("AIChat.neg_deals", onNegDeals) end
if RegisterEvent then RegisterEvent("AIChat.neg_route", onNegRoute); RegisterEvent("AIChat.neg_bribe_done", onNegBribeDone); RegisterEvent("AIChat.neg_delivery", onNegDelivery) end
if RegisterEvent then RegisterEvent("AIChat.neg_items", onNegItems); RegisterEvent("AIChat.neg_settled", onNegSettled); RegisterEvent("AIChat.neg_cargo", onNegCargo) end
pcall(tbl.ensureRegistered)
log("aic_table.lua loaded")
