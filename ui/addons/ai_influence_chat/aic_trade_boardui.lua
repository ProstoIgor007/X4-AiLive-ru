-- aic_trade_boardui.lua - UI-CANVAS-13 POWER > TRADE (Ken approved 2026-11-08; "AiLive UI - Every Screen" v78, Trade).
-- Your supply contracts (aic_supply.lua #787) and Codex's SUP-1 supplier-share evidence: each contract's terms, the last six
-- hours at the station (your ships' deliveries, what others supplied, what it wanted), your share of its supply - a lower bound,
-- "not known yet" before six fully covered hours, never a guess - what the manager tells you (their delivered words, DEC-89), and
-- renewal with every decision's reason. Read only: A.SupplyBoardRows() (Codex's read model; available=false says "not available
-- yet", never zero). No model call, no new state. SETTINGS: ECONOMIC > CONTRACTS "What a buyer tells you" (THEIR OWN TOTALS* /
-- ONLY WHAT YOUR SENSORS SAW / NOTHING, Codex's SUP-1 key) and the existing supply rows. Who reads it: the player, deciding which
-- station to keep supplying and whether a contract will be renewed. The CORPS method: 3 tables + the hub's 2 + the strip = 6 of 21.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][TRADEB] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function num(x, d) local n = tonumber(x); if n == nil then return d end; return n end
local function cr(n)
    n = math.floor(tonumber(n) or 0)
    local t = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. t .. " Cr"
end
local function ago(sec)
    local t = (A.TimeAgo and A.TimeAgo(math.max(0, num(sec, 0)) / 3600)) or ""
    return (t ~= "") and t or "earlier"
end
local STATE = { active = "ACTIVE", broken = "BROKEN", ended = "ENDED" }
local STATE_COL = { active = "good", broken = "bad", ended = "dim" }
local RENEW = { signed = "SIGNED", extended = "EXTENDED", countered = "COUNTER-OFFER", counter = "COUNTER-OFFER", refused = "REFUSED", broken = "BROKEN",
                released = "RELEASED" }

-- pure: the page. o = { rows (A.SupplyBoardRows()), now (game seconds), mode ("buyer" | "sensor" | "off") } -> { contracts, ... }
function A.TradeFacts(o)
    o = o or {}
    local R = o.rows or {}
    local now = num(o.now, 0)
    local mode = s(o.mode)
    local out = { available = R.available == true, contracts = {}, short = {} }
    for _, c in ipairs(R.contracts or {}) do
        if type(c) == "table" then
            local st = s(c.state)
            local r = { id = s(c.id), station = s(c.station), ware = s(c.ware), realm = s(c.realm), state = STATE[st] or string.upper(st),
                        col = STATE_COL[st] or "dim", open = (st == "active") }
            local met, k = math.floor(num(c.met, 0)), math.floor(num(c.k, 0))
            -- live #1108b462: a contract released by agreement read "ENDED", "0 of 0" and "TERM over" - say how it ended, and that no
            -- hour came due (the contract's own last renewal entry says released)
            local lastR = type(c.renewal) == "table" and c.renewal[#c.renewal] or nil
            local released = st ~= "active" and type(lastR) == "table" and s(lastR.kind) == "released"
            if released then r.state = "RELEASED" end
            local metWords = (k == 0) and "no hour came due" or (met .. " of " .. k)
            r.line = s(c.ware) .. ((k == 0) and " - no hour came due" or (" - met " .. met .. " of " .. k .. " h"))
                .. ((c.share and c.share.known) and (" - your share at least " .. math.floor(num(c.share.pct, 0)) .. "%") or "")
            r.terms = { { "QUOTA", math.floor(num(c.quota, 0)) .. " an hour" },
                        { "PREMIUM", math.floor(num(c.premiumPct, 0)) .. "% over the price, paid by " .. s(c.realm) },
                        { "HOURS MET", metWords .. ((num(c.short, 0) > 0) and (" (" .. math.floor(num(c.short, 0)) .. " short)") or "") },
                        { "TERM", (c.termLeft ~= nil) and (math.max(1, math.ceil(num(c.termLeft, 0) / 3600)) .. " h left")
                            or ((st == "active") and "running" or (released and "released by agreement" or "over")) },
                        { "PAID SO FAR", cr(c.paid) .. ((num(c.owed, 0) > 0) and (" - " .. cr(c.owed) .. " owed to you") or "") } }
            -- the last six hours
            r.hours = {}
            for _, h in ipairs(c.hours or {}) do
                local line
                if h.observed then
                    line = "you " .. math.floor(num(h.p, 0)) .. ", others at least " .. math.floor(num(h.o, 0)) .. ", it wanted " .. math.floor(num(h.n, 0))
                elseif h.ownKnown then
                    line = "you " .. math.floor(num(h.p, 0)) .. " - what others supplied is not known (your sensors only)"
                else
                    line = (mode == "off") and "not observed - the station tells you nothing (your setting)" or "not observed yet"
                end
                r.hours[#r.hours + 1] = { k = math.floor(num(h.k, 0)), line = line, bar = h.observed and (num(h.p, 0) / math.max(1, num(h.p, 0) + num(h.o, 0))) or nil }
            end
            -- your share: a lower bound, or why it is not known
            if c.share and c.share.known then
                r.share = "At least " .. math.floor(num(c.share.pct, 0)) .. "% of its supply over the last six hours came from your ships - a lower"
                    .. " bound: others may have supplied more than it told you."
            else
                r.share = "Not known yet: " .. s(c.share and c.share.why or "six fully covered hours are required.")
            end
            r.statement = (type(c.statement) == "table" and s(c.statement.text) ~= "")
                and ('"' .. s(c.statement.text) .. '" (' .. ago(now - num(c.statement.at, now)) .. ")")
                or ((mode == "buyer") and "Nothing yet: the manager reports their totals once an hour has been fully covered."
                    or ((mode == "sensor") and "The manager tells you nothing: your setting counts only what your sensors saw."
                        or "The manager tells you nothing (your setting)."))
            r.renewal = {}
            for i = #(c.renewal or {}), 1, -1 do
                local e = c.renewal[i]
                -- 530 (live 529: "BROKEN - broken - 2 hours short in a row"): the stored reason may begin with the chip's own word
                local chip, why = RENEW[s(e.kind)] or string.upper(s(e.kind)), s(e.why)
                local lead = string.lower(chip) .. " - "
                if string.lower(why):sub(1, #lead) == lead then why = why:sub(#lead + 1) end
                r.renewal[#r.renewal + 1] = { when = ago(now - num(e.at, now)), chip = chip, why = why }
            end
            out.contracts[#out.contracts + 1] = r
        end
    end
    table.sort(out.contracts, function(a, b) if a.open ~= b.open then return a.open end; return a.id > b.id end)
    local nAct = 0
    for _, r in ipairs(out.contracts) do if r.open then nAct = nAct + 1 end end
    out.count = nAct .. " active" .. ((#out.contracts > nAct) and (" - " .. (#out.contracts - nAct) .. " ended") or "")
    for _, x in ipairs(R.short or {}) do if type(x) == "table" then out.short[#out.short + 1] = s(x.station) .. " (" .. s(x.realm) .. ") is short of " .. s(x.ware) end end
    out.rules = { "A share buys a hearing, never loyalty: a manager whose station you keep supplied speaks for you at their court (INFLUENCE > THE COURT).",
                  "Every hour you meet the quota the station's own realm pays the premium; an hour short is counted, and too many short hours break the contract.",
                  "Your share is only what the station's own figures prove - before six fully covered hours it is not known, and it is never guessed.",
                  "Renewal is the manager's decision, with a reason you can read here: signed, extended, a counter-offer, or refused." }
    out.settings = "SETTINGS: ECONOMIC > CONTRACTS \"What a buyer tells you\" " .. ((mode == "buyer") and "THEIR OWN TOTALS"
        or ((mode == "sensor") and "ONLY WHAT YOUR SENSORS SAW" or "NOTHING")) .. ", and the supply rows above it."
    return out
end

-- CLAUDE 932 TRADE-PROFIT-1 UI: what your ships and stations earned (Gemini's A.ProfitSummary, player-owned only). Pure.
-- sum = A.ProfitSummary(); on = A.ProfitEnabled(); max rows; labelOf(wareId) -> name. -> { state = off|na|none|ok, rows, more, build }
local function signedCr(n) n = math.floor(tonumber(n) or 0); return ((n > 0) and "+" or "") .. cr(n) end
function A.TradeEarnings(sum, on, max, labelOf)
    if on == false then return { state = "off", rows = {}, more = 0 } end
    if type(sum) ~= "table" or sum.available ~= true then return { state = "na", rows = {}, more = 0 } end
    local lab = (type(labelOf) == "function") and labelOf or function(w) return s(w) end
    local rows, more, bN, bSp = {}, 0, 0, 0
    for _, v in ipairs(sum.objects or {}) do
        if type(v) == "table" then
            local bw = type(v.buildstorage) == "table" and v.buildstorage.week or {}
            bN, bSp = bN + num(bw.deliveries, 0), bSp + num(bw.spend, 0)
            local wk, pr = v.week or {}, v.production or {}
            local starved = type(pr.starved) == "table" and pr.starved or {}
            if num(wk.income, 0) ~= 0 or num(wk.spend, 0) ~= 0 or num(pr.finished, 0) > 0 or #starved > 0 then
                if #rows < (tonumber(max) or 5) then
                    local p = num(wk.profit, 0)
                    local sub = { "today " .. signedCr(v.day and v.day.profit) }
                    local tw = type(v.topWares) == "table" and v.topWares[1] or nil
                    if tw and s(tw.label) ~= "" then sub[#sub + 1] = "mostly " .. s(tw.label) end
                    if num(pr.finished, 0) > 0 then sub[#sub + 1] = math.floor(num(pr.finished, 0)) .. " production cycles finished" end
                    if #starved > 0 then
                        local names = {}
                        for i = 1, math.min(3, #starved) do names[#names + 1] = lab(starved[i]) end
                        sub[#sub + 1] = "waiting on " .. table.concat(names, ", ")
                    end
                    rows[#rows + 1] = { name = (s(v.name) ~= "") and s(v.name) or s(v.id), where = s(v.sector), value = signedCr(p),
                                        tone = (p > 0) and "good" or ((p < 0) and "bad" or "dim"), kind = s(v.kind), sub = table.concat(sub, "; ") }
                else more = more + 1 end
            end
        end
    end
    local build = (bN > 0) and (math.floor(bN) .. " construction deliveries this week (" .. cr(bSp) .. "), counted apart from trade") or nil
    return { state = (#rows == 0) and "none" or "ok", rows = rows, more = more, build = build }
end

local ui = A._tradeUI or { sel = nil }
A._tradeUI = ui
local C = {
    cyan = { r = 79, g = 195, b = 255, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 }, red = { r = 226, g = 96, b = 76, a = 100 },
    green = { r = 61, g = 220, b = 132, a = 100 }, grey = { r = 143, g = 182, b = 216, a = 100 }, panel = { r = 7, g = 17, b = 29, a = 100 },
    card = { r = 10, g = 26, b = 43, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, sel = { r = 26, g = 122, b = 194, a = 100 },
    value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, soft = { r = 207, g = 230, b = 251, a = 100 },
    track = { r = 14, g = 34, b = 54, a = 100 }, clear = { r = 0, g = 0, b = 0, a = 0 },
}
local TONE = { good = C.green, bad = C.red, dim = C.grey }

local function draw(frame, x, y, w, h)
    local hub = rawget(_G, "AIC_Hub_Menu")
    local K = hub and hub.kit
    local Helper = rawget(_G, "Helper")
    if not (K and Helper) then return end
    local SX, SY = Helper.scaleX, Helper.scaleY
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
    local rows = {}
    if A.SupplyBoardRows then local ok, r = pcall(A.SupplyBoardRows); if ok and type(r) == "table" then rows = r end end
    local mode = "buyer"
    if A.SupplyShareMode then local ok, m = pcall(A.SupplyShareMode); if ok and m then mode = tostring(m) end end
    local F = A.TradeFacts({ rows = rows, now = (A.GameSeconds and A.GameSeconds()) or 0, mode = mode })
    local gap = SX(10)
    local lw = math.floor(w * 0.28)
    local cw = math.floor(w * 0.44)
    local rw = w - lw - cw - 2 * gap
    local cx, rx = x + lw + gap, x + lw + cw + 2 * gap

    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 30)
    head(lt, 3, "TRADE", F.available and F.count or "not available yet")
    if not F.available then
        line(lt, 3, "Your supply records are not available yet.", C.amber, K.font(7))
    elseif #F.contracts == 0 then
        line(lt, 3, "No supply contract on record.", C.value)
        line(lt, 3, "A station's manager signs one in conversation: ask them what their station needs. Your ships then deliver; the station's"
            .. " realm pays a premium each hour you meet the quota.", C.label, K.font(7))
    end
    local cur
    for _, r in ipairs(F.contracts) do if r.id == ui.sel then cur = r end end
    cur = cur or F.contracts[1]
    for _, r in ipairs(F.contracts) do
        local on = (cur and r.id == cur.id)
        local row = lt:addRow(true, { bgColor = on and C.sel or C.card })
        row[1]:setColSpan(2):createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.sel })
            :setText(asc(r.station), { halign = "left", fontsize = K.font(8) })
        row[1].handlers.onClick = act(function() ui.sel = r.id end)
        row[3]:createText(asc(r.state), { color = TONE[r.col] or C.label, fontsize = K.font(7), halign = "right" })
        line(lt, 3, "  " .. r.line, C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("trade_list", lt) end

    local ct = tbl(3, { x = cx, y = y, width = cw, maxVisibleHeight = h })
    ct:setColWidthPercent(1, 26)
    if not cur then
        head(ct, 3, "NO CONTRACT")
        line(ct, 3, "Nothing to show until a manager signs one. Every hour your ships supply - met or short - will be listed here.", C.label, K.font(7))
    else
        head(ct, 3, string.upper(cur.station) .. " - " .. cur.state)
        line(ct, 3, cur.ware .. " for " .. cur.realm, C.soft, K.font(7))
        for _, kv in ipairs(cur.terms) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. kv[1]), { color = C.grey, fontsize = K.font(7) })
            r[2]:setColSpan(2):createText(asc(kv[2]), { color = C.value, fontsize = K.font(7) })
        end
        head(ct, 3, "THE LAST SIX HOURS")
        if #cur.hours == 0 then line(ct, 3, "  No hour on record yet.", C.label, K.font(7)) end
        local _Cm = rawget(_G, "Color")
        for _, hh in ipairs(cur.hours) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  hour " .. hh.k), { color = C.value, fontsize = K.font(7) })
            r[2]:setColSpan(2):createText(asc(hh.line), { color = C.label, fontsize = K.font(7), wordwrap = true })
            if hh.bar then
                local br = ct:addRow(true, { bgColor = C.clear })
                br[1]:setColSpan(3):createStatusBar({ current = math.floor(hh.bar * 100), start = math.floor(hh.bar * 100), max = 100, valueColor = C.green,
                    markerColor = _Cm and _Cm["statusbar_marker_hidden"], cellBGColor = C.track, width = math.max(1, cw), height = SY(4), scaling = false })
            end
        end
        head(ct, 3, "YOUR SHARE OF ITS SUPPLY")
        line(ct, 3, cur.share, C.label, K.font(7))
        head(ct, 3, "WHAT THE MANAGER TELLS YOU")
        line(ct, 3, cur.statement, C.value, K.font(7))
        head(ct, 3, "RENEWAL")
        if #cur.renewal == 0 then line(ct, 3, "  No renewal decided yet.", C.label, K.font(7)) end
        for _, e in ipairs(cur.renewal) do
            local r = ct:addRow(true, { bgColor = C.card })
            r[1]:createText(asc("  " .. e.when), { color = C.value, fontsize = K.font(7) })
            r[2]:setColSpan(2):createText(asc(e.chip .. ((e.why ~= "") and (" - " .. e.why) or "")), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
    end
    if hub.keepScroll then hub.keepScroll("trade_one", ct) end

    local rt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(2, 24)
    -- CLAUDE (Codex paused) 613 REACH-2 part 2 (canvas Trade artboard): what managers asked of you, what your ships delivered, HAIL
    local asks = {}
    if A.ReachRequests then
        local okR, r = pcall(A.ReachRequests, A._reach, (A.GameSeconds and A.GameSeconds()) or 0)
        if okR and type(r) == "table" then asks = r end
    end
    head(rt, 2, "REQUESTS TO YOU", "the last day")
    if #asks == 0 then line(rt, 2, "None.", C.label, K.font(7)) end
    for _, q in ipairs(asks) do
        local r1 = rt:addRow(true, { bgColor = C.card })
        r1[1]:createText(asc("  " .. q.title .. "  [" .. q.chip .. "]"), { color = (q.chip == "MET" or q.chip == "KEPT") and C.green or C.value, fontsize = K.font(8) })
        -- 716: greyed over a live channel, as on CORPS and GOVERNMENT (StationHail refuses then; the press did nothing visible)
        r1[2]:createButton({ active = not hub.overComm, bgColor = C.sel, highlightColor = C.head }):setText("HAIL", { halign = "center", fontsize = K.font(7) })
        r1[2].handlers.onClick = act(function() if A.StationHail then A.StationHail(q.stn, q.title) end end)
        line(rt, 2, "  " .. q.asked .. ". " .. q.got .. ".", C.label, K.font(7))
    end
    head(rt, 2, "STATIONS SHORT OF SUPPLY")
    if #F.short == 0 then line(rt, 2, "None reported.", C.label, K.font(7)) end   -- SHOW-DONT-TELL-1 (509)
    for _, x2 in ipairs(F.short) do line(rt, 2, "- " .. x2, C.label, K.font(7)) end
    -- live 939: the contracts settings line closes the contracts sections, above the earnings (it read as an earnings setting below)
    line(rt, 2, F.settings, C.grey, K.font(7))
    -- CLAUDE 932 TRADE-PROFIT-1 UI: WHAT THEY EARNED, from A.ProfitSummary through the pure rows above
    local okP, sumP = pcall(function() return A.ProfitSummary and A.ProfitSummary() or nil end)
    local onP = true
    if A.ProfitEnabled then local okE, e = pcall(A.ProfitEnabled); if okE then onP = (e ~= false) end end
    local E = A.TradeEarnings(okP and sumP or nil, onP, 5, A.ProfitWareLabel)
    -- live 932: "No sale ... recorded yet" - tracking starts with the feature, so never claim none happened
    head(rt, 2, "WHAT THEY EARNED - 7 DAYS")   -- live 932: the right-hand note was cut off in this column
    if E.state == "off" then line(rt, 2, "Not tracked (ECONOMIC > YOUR STATIONS \"Ship and station earnings\" is OFF).", C.label, K.font(7))
    elseif E.state == "na" then line(rt, 2, "Earnings are not available yet.", C.amber, K.font(7))
    elseif E.state == "none" then line(rt, 2, "No sale or purchase recorded yet.", C.label, K.font(7)) end
    for _, er in ipairs(E.rows) do
        local r1 = rt:addRow(true, { bgColor = C.card })
        r1[1]:createText(asc("  " .. er.name .. ((er.where ~= "") and (" (" .. er.where .. ")") or "")), { color = C.value, fontsize = K.font(8) })
        r1[2]:createText(asc(er.value), { color = TONE[er.tone] or C.label, fontsize = K.font(8), halign = "right" })
        line(rt, 2, "  " .. er.sub, C.label, K.font(7))
    end
    if E.more > 0 then line(rt, 2, "  and " .. E.more .. " more", C.grey, K.font(7)) end
    if E.build then line(rt, 2, E.build, C.grey, K.font(7)) end
    if hub.keepScroll then hub.keepScroll("trade_how", rt) end
end

A.TradeBoardDraw = draw
A.ACCT_VIEWS = A.ACCT_VIEWS or {}
A.ACCT_VIEWS.TRADE = { label = "TRADE", order = 40, draw = draw }
log("aic_trade_boardui.lua loaded")
