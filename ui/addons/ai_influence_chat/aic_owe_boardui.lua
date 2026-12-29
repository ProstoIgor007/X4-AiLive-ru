-- aic_owe_boardui.lua - UI-CANVAS-15 POWER > YOUR ACCOUNT > WHAT YOU OWE (Ken approved 2026-11-08; Every Screen v80, Loans).
-- Your loans (aic_loans.lua #892), each in full: terms, the schedule paid / due / missed, the pledge, the banker's words and
-- (after a default) their decision, the record; an offer on the table; who will lend; how a loan works.
-- Read only: A._loan (list, offers, rec), A.LOAN (the ECONOMIC > LOANS settings) and your balance. No model call, no new state;
-- the existing ECONOMIC > LOANS rows govern it. Who reads it: the player, before an installment falls or after a default.
-- The CORPS method: 3 tables + the hub's 2 + the POWER strip + the YOUR ACCOUNT strip = 7 of the engine's 21. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][OWE] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function num(x, d) local n = tonumber(x); if n == nil then return d end; return n end
local function cr(n) if A.LoanCredits then return A.LoanCredits(n) end; return tostring(math.floor(tonumber(n) or 0)) .. " Cr" end
local function ago(sec)
    local t = (A.TimeAgo and A.TimeAgo(math.max(0, num(sec, 0)) / 3600)) or ""
    return (t ~= "") and t or "earlier"
end
local function inn(sec)   -- a time still to come, as a player says it
    sec = num(sec, 0)
    if sec <= 0 then return "now" end
    local h = math.floor(sec / 3600)
    if h < 1 then return "within the hour" end
    if h < 48 then return "in " .. h .. " h" end
    return "in " .. math.floor(h / 24) .. " days"
end
local STATE = { active = "ACTIVE", default = "DEFAULT", repaid = "REPAID", written_off = "WRITTEN OFF", seized = "SEIZED",
                surrendered = "SURRENDERED", returned = "RETURNED", void = "VOID" }
local STATE_COL = { active = "good", default = "bad", seized = "bad", surrendered = "bad" }
local CHOICE = { reschedule = "offered new terms", write_off = "wrote the debt off", wait = "chose to wait", seize_pledge = "called in the pledge",
                 demand_ship = "demanded one of your ships", mark_debtor = "posted you as a debtor" }
local REC = { lent = "LENT", installment = "PAID", payment = "PAID", ["late payment"] = "PAID", missed = "MISSED", default = "DEFAULT",
              rescheduled = "NEW TERMS", repaid = "REPAID", written_off = "WRITTEN OFF", seized = "SEIZED", surrendered = "SURRENDERED",
              returned = "RETURNED", void = "VOID" }
local REC_TEXT = { lent = "lent into your account", installment = "installment taken", payment = "payment taken", ["late payment"] = "late payment taken",
                   missed = "installment not paid", default = "the loan went into default; the banker decides what follows",
                   rescheduled = "new terms signed", repaid = "repaid in full - the loan is closed", written_off = "the banker wrote the debt off",
                   seized = "the pledged ship was taken", surrendered = "a ship handed over to settle the debt", returned = "money returned",
                   void = "the lender is gone - the debt is void" }

local function n1pct(p)   -- 8 -> "8%", 7.5 -> "7.5%"
    p = math.floor((tonumber(p) or 0) * 10 + 0.5) / 10
    return ((p == math.floor(p)) and string.format("%d", p) or string.format("%.1f", p)) .. "%"
end

-- pure: the page. o = { loans, offers, loan (A.LOAN), k (A.LOAN_K), now (game seconds), balance } -> { loans, totals, offers, ... }
function A.OweFacts(o)
    o = o or {}
    local LS, KK = o.loan or A.LOAN or {}, o.k or A.LOAN_K or {}
    local now = num(o.now, 0)
    local out, owedAll, due6, open = {}, 0, 0, 0
    for _, l in ipairs(o.loans or {}) do
        if type(l) == "table" then
            local st = s(l.state)
            local owed = math.max(0, math.floor(num(l.owed, 0)))
            local isOpen = (st == "active" or st == "default")
            local n, k, inst = math.floor(num(l.n, 0)), math.floor(num(l.k, 0)), math.floor(num(l.inst, 0))
            local period = math.max(1, num(l.period_h, 6))
            local r = { ref = s(l.ref), state = STATE[st] or string.upper(st), col = STATE_COL[st] or "dim", lender = s(l.fname),
                        by = (s(l.by) ~= "") and s(l.by) or s(l.fname), owed = cr(owed), open = isOpen }
            if isOpen then
                open = open + 1
                owedAll = owedAll + owed
                if st == "active" and num(l.due, now) - now <= 6 * 3600 then due6 = due6 + math.min(inst, owed) end
            end
            local misses = math.floor(num(l.misses, 0))
            if st == "active" then
                r.line = "next " .. cr(math.min(inst, owed)) .. " " .. inn(num(l.due, now) - now) .. " - " .. k .. " of " .. n .. " paid - "
                    .. ((misses > 0) and (misses .. " missed") or "no misses")
            elseif st == "default" then
                r.line = misses .. " missed - " .. (((l.decided and #l.decided > 0) and ("the banker " .. (CHOICE[s(l.decided[#l.decided].c)] or "decided")))
                    or "the banker is deciding")
            else
                r.line = string.lower(r.state) .. " " .. ago(now - num(l.hist and l.hist[#l.hist] and l.hist[#l.hist].t, now)) .. " - " .. k .. " of " .. n
            end
            local band = s(l.rate)
            r.terms = { { "LENT", cr(l.principal) }, { "RATE", ((band ~= "") and (band .. " - ") or "") .. n1pct(l.pct) .. " a term" },
                        { "TERM", math.floor(num(l.term_h, 0)) .. " h" }, { "EVERY", math.floor(period) .. " h, " .. cr(inst) }, { "OWED", cr(owed) } }
            -- the schedule: paid, missed, due, to come
            local paidT, missT = {}, {}
            for _, h in ipairs(l.hist or {}) do
                if h.w == "installment" or h.w == "late payment" then paidT[#paidT + 1] = num(h.t, now) end
                if h.w == "missed" then missT[#missT + 1] = num(h.t, now) end
            end
            r.sched = {}
            for i = 1, math.min(n, 12) do
                local tile
                if i <= k then
                    tile = { n = i, kind = "PAID", when = paidT[i] and ago(now - paidT[i]) or "paid" }
                elseif isOpen and i <= k + misses then
                    local mt = missT[#missT - (k + misses - i)]
                    tile = { n = i, kind = "MISSED", when = mt and ago(now - mt) or "missed" }
                elseif isOpen and i == k + misses + 1 then
                    tile = { n = i, kind = "DUE", when = (num(l.due, now) < now) and "overdue" or inn(num(l.due, now) - now) }
                elseif isOpen then
                    tile = { n = i, kind = "TO COME", when = inn(num(l.due, now) - now + (i - k - misses - 1) * period * 3600) }
                end
                if tile then tile.amt = cr(inst); r.sched[#r.sched + 1] = tile end
            end
            -- the pledge
            local pl = l.pledge
            if type(pl) == "table" then
                r.pledge = isOpen and ("Your " .. s(pl.name) .. " " .. s(pl.code) .. ((num(pl.value, 0) > 0) and (" (worth about " .. cr(pl.value) .. ")") or "")
                    .. ". It stays yours while you pay. After a default the banker may call it in - they decide, and a ship is never taken twice.")
                    or ("The " .. s(pl.name) .. " " .. s(pl.code) .. " is no longer pledged.")
            else
                r.pledge = "No ship pledged." .. ((isOpen and (KK.SYNDICATE or {})[s(l.fac)]) and (" A syndicate banker may still demand one of your"
                    .. " ships instead of the debt - you are asked, and only a ship you could hand over can be named.") or "")
            end
            -- the banker: their words, then what they decided (never decided for them)
            local last = l.decided and l.decided[#l.decided]
            if type(last) == "table" then
                r.words = (s(last.say) ~= "") and ('"' .. s(last.say) .. '"') or nil
                r.bankerWhy = "After the default " .. r.by .. " " .. (CHOICE[s(last.c)] or "decided") .. " (" .. ago(now - num(last.t, now)) .. ")."
            elseif st == "default" then
                r.bankerWhy = "In default after " .. misses .. " missed (your setting: " .. num(LS.MISSES, 2) .. "). " .. r.by .. " is deciding what"
                    .. " follows, in the background; if no answer comes it is held, never decided for them."
            else
                r.words = (s(l.said) ~= "") and ('"' .. s(l.said) .. '"') or nil
                r.bankerWhy = isOpen and ("Their reason at the signing. After a default they decide from their own menu: new terms, write it off, wait,"
                    .. " call in the pledge, demand a ship, or post you as a debtor.") or ("This loan stays on your record with " .. r.lender .. ".")
            end
            if type(l.offer) == "table" and num(l.offer.exp, 0) > now then
                r.offer = ((l.offer.kind == "demand") and ("Hand over the " .. s(l.offer.name) .. " (" .. s(l.offer.code) .. ")")
                    or ("New terms: repay " .. cr(l.offer.total) .. " in " .. s(l.offer.n) .. " installments of " .. cr(l.offer.inst)))
                    .. " - answer " .. inn(num(l.offer.exp, now) - now) .. " in their channel."
            end
            -- the record, newest first
            r.record = {}
            for i = #(l.hist or {}), 1, -1 do
                local h = l.hist[i]
                r.record[#r.record + 1] = { when = ago(now - num(h.t, now)), chip = REC[s(h.w)] or string.upper(s(h.w)),
                                            text = (REC_TEXT[s(h.w)] or s(h.w)) .. ((num(h.a, 0) > 0) and (": " .. cr(h.a)) or "") .. "." }
                if #r.record >= 8 then break end
            end
            out[#out + 1] = r
        end
    end
    -- as the approved canvas lists them: active, then in default, then settled; newest first within each
    local RANK = { ACTIVE = 1, DEFAULT = 2 }
    table.sort(out, function(a, b)
        local ra, rb = RANK[a.state] or 3, RANK[b.state] or 3
        if ra ~= rb then return ra < rb end
        return a.ref > b.ref
    end)
    local nAct, nDef = 0, 0
    for _, r in ipairs(out) do if r.state == "ACTIVE" then nAct = nAct + 1 elseif r.state == "DEFAULT" then nDef = nDef + 1 end end
    local offers = {}
    for _, f in pairs(o.offers or {}) do
        if type(f) == "table" then
            local left = num(f.t, now) + num(KK.OFFER_S, 900) - now
            if left > 0 then
                offers[#offers + 1] = s(f.by) .. " (" .. s(f.fname) .. ") offered " .. cr(f.amt) .. " over " .. math.floor(num(f.term_h, 24)) .. " h at the "
                    .. s(f.rate) .. " band" .. ((type(f.pledge) == "table") and (", your " .. s(f.pledge.name) .. " pledged") or "")
                    .. ". Say yes in their channel to sign " .. inn(left) .. " - nothing moves until " .. s(f.fname) .. " really pays."
            end
        end
    end
    local who = math.floor(num(LS.WHO, 2))
    return { loans = out, offers = offers,
             count = nAct .. " active" .. ((nDef > 0) and (" - " .. nDef .. " in default") or "") .. ((#out > open) and (" - " .. (#out - open) .. " settled") or ""),
             totals = { { "Owed in all", cr(owedAll) }, { "Due in the next 6 h", cr(due6) },
                        { "Your balance", (o.balance ~= nil) and cr(o.balance) or "not read yet" }, { "Loans at once", open .. " of " .. num(LS.MAX, 3) } },
             lenders = (LS.ON == false) and "Lending is switched off in SETTINGS: no one lends to you."
                 or (({ "Only the bank lends: the Teladi Company's managers and representatives.",
                        "The bank and the syndicate lend: the Teladi Company and the Vigor Syndicate.",
                        "Every realm friendly to you may lend, the bank and the syndicate among them." })[who] or ""),
             rules = { "A lender's people lend from its reserve - at most " .. num(LS.SHARE, 25) .. "% of it now (your setting); every credit moves for real.",
                       "An installment is taken from your account every " .. num(LS.PERIOD_H, 6) .. " h; " .. num(LS.MISSES, 2) .. " missed is a default.",
                       "After a default the banker decides what follows - new terms, write it off, wait, call in the pledge, demand a ship or post"
                           .. " you as a debtor. It is never decided for them.",
                       "Ask any of the lender's people to repay early, or to catch up on what you missed." },
             settings = "SETTINGS: ECONOMIC > LOANS (who lends, how much, the rate, the term, how often, misses before a default, what follows)." }
end

local ui = A._oweUI or { sel = nil }
A._oweUI = ui
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, bad = C.red, dim = C.grey }
local KIND = { PAID = C.green, MISSED = C.red, DUE = C.cyan, ["TO COME"] = C.grey }

local function draw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper) then return end
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.highlightMode = props.highlightMode or "off"
        props.backgroundID, props.backgroundColor = "solid", props.backgroundColor or C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right)
        local r = t:addRow(true, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. asc(title), { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end
    if A.LoanHydrate and not A._loanHydrated then pcall(A.LoanHydrate) end
    local bal
    pcall(function() bal = GetPlayerMoney() end)
    local S = A._loan or {}
    local F = A.OweFacts({ loans = S.list, offers = S.offers, now = (A.GameSeconds and A.GameSeconds()) or 0, balance = bal })
    local gap = SX(10)
    local lw = math.floor(w * 0.28)
    local cw = math.floor(w * 0.44)
    local rw = w - lw - cw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + cw + 2 * gap

    -- left: your loans, in all
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 34)
    head(lt, 3, "WHAT YOU OWE", F.count)
    if #F.loans == 0 then
        line(lt, 3, "You owe nothing: no loan is on the books.", C.value)
    end
    local cur
    for _, r in ipairs(F.loans) do if r.ref == ui.sel then cur = r end end
    cur = cur or F.loans[1]
    for _, r in ipairs(F.loans) do
        local on = (cur and r.ref == cur.ref)
        local row = lt:addRow(true, { bgColor = on and C.sel or C.card })
        row[1]:setColSpan(2):createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.sel })
            :setText(asc(r.lender), { halign = "left", fontsize = K.font(8) })
        row[1].handlers.onClick = act(function() ui.sel = r.ref end)
        row[3]:createText(asc(r.state), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
        line(lt, 3, "  owed " .. r.owed .. " - " .. r.line, C.label, K.font(7))
    end
    head(lt, 3, "IN ALL")
    for _, kv in ipairs(F.totals) do
        local row = lt:addRow(true, { bgColor = C.card })
        row[1]:setColSpan(2):createText(asc("  " .. kv[1]), { color = C.label, fontsize = K.font(7) })
        row[3]:createText(asc(kv[2]), { color = C.value, fontsize = K.font(7), halign = "right" })
    end
    if hub.keepScroll then hub.keepScroll("owe_loans", lt) end

    -- centre: one loan in full
    local ct = tbl(4, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    if not cur then
        head(ct, 4, "NO LOAN")   -- SHOW-DONT-TELL-1 (510): the heading says it
    else
        head(ct, 4, string.upper(cur.lender) .. " - " .. cur.state)
        line(ct, 4, cur.by, C.soft, K.font(7))
        for _, kv in ipairs(cur.terms) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. kv[1]), { color = C.grey, fontsize = K.font(7) })
            r[2]:setColSpan(3):createText(asc(kv[2]), { color = C.value, fontsize = K.font(7) })
        end
        head(ct, 4, "THE SCHEDULE")
        local r
        for i, t in ipairs(cur.sched) do
            local c = ((i - 1) % 4) + 1
            if c == 1 then r = ct:addRow(true, { bgColor = C.clear }) end
            r[c]:createText(asc(t.kind .. " " .. t.n .. "\n" .. t.amt .. "\n" .. t.when), { color = KIND[t.kind] or C.label, fontsize = K.font(7) })
        end
        if #cur.sched == 0 then line(ct, 4, "No installments left.", C.label, K.font(7)) end
        head(ct, 4, "THE PLEDGE")
        line(ct, 4, cur.pledge, C.label, K.font(7))
        head(ct, 4, "THE BANKER")
        if cur.words then line(ct, 4, cur.words, C.value, K.font(7)) end
        line(ct, 4, cur.bankerWhy, C.label, K.font(7))
        if cur.offer then line(ct, 4, cur.offer, C.amber, K.font(7)) end
        head(ct, 4, "THE RECORD")
        for _, e in ipairs(cur.record) do
            local rr = ct:addRow(true, { bgColor = C.card })
            rr[1]:createText(asc("  " .. e.when), { color = C.value, fontsize = K.font(7) })
            rr[2]:createText(asc(e.chip), { color = C.cyan, fontsize = K.font(7) })
            rr[3]:setColSpan(2):createText(asc(e.text), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
    end
    if hub.keepScroll then hub.keepScroll("owe_loan", ct) end

    -- right: an offer on the table, who will lend, how a loan works
    local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    head(rt, 1, "AN OFFER ON THE TABLE")
    if #F.offers == 0 then line(rt, 1, "None.", C.label, K.font(7)) end
    for _, f in ipairs(F.offers) do line(rt, 1, f, C.amber, K.font(7)) end
    head(rt, 1, "WHO WILL LEND")
    line(rt, 1, F.lenders, C.label, K.font(7))
    line(rt, 1, F.settings, C.grey, K.font(7))
    if hub.keepScroll then hub.keepScroll("owe_how", rt) end
end

A.OweDraw = draw
log("aic_owe_boardui.lua loaded")
