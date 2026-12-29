-- aic_power.lua - #786 SPEC-4X-POWER-01 piece A: THE POWER TAB, a read-only Power & Influence view.
--
-- The spec's rule: "owning a sector, influencing one politically, and controlling its commercial supply are separate
-- facts", and "none should automatically transform into another". So four columns, each from its own source, none
-- computed from another, no score that adds them up:
--   OWNED        - the engine's owner field (MD Power_census: find_sector / find_station owner=player)
--   STANDING     - every faction's relationto the player, in vanilla's own bands; offers on the table (aic_strategy)
--   TRADE        - contracts done for each faction (aic_service), warship deals (aic_warneed), and the money that moved
--                  through our dealings (the #784 ledger, the engine's own deltas)
--   SWORN        - the voluntary associations (aic_politics' vassal registry), each with the sectors and stations the
--                  vassal STILL owns - swearing to the player transfers nothing
-- Its own file: aic_uix.lua is past the editor limit; aic_hub.lua draws it through extraTabs like CORPS.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][POWER] " .. tostring(m)) end end
-- #85 review: a realm as the player reads it - the name in hand (the census, the councils' picture), else the engine's; never
-- the raw id (the POWER tab fell back to it; aic_uix FacDisplay)
local function realmName(nm, id)
    if A.FacDisplay then return A.FacDisplay(nm, id, "an unknown realm") end
    nm = tostring(nm or "")
    return (nm ~= "" and nm ~= tostring(id or "")) and nm or "an unknown realm"
end

A.POWER = { ASK_S = 10 }
A._power = A._power or { cen = nil, asked = -1000 }

-- vanilla's relation bands (md.PlayerReputation's $FactionRelation table, the same one #664's standing milestones read)
local BANDS = { { -1.00, -0.10, "enemy" }, { -0.10, -0.01, "unfriendly" }, { -0.01, 0.01, "neutral" },
                { 0.01, 0.10, "friendly" }, { 0.10, 0.50, "member" }, { 0.50, 1.00, "ally" } }
function A.PowerBand(rel)
    rel = tonumber(rel)
    if not rel then return nil end
    if rel <= -0.10 then return "enemy" end
    if rel <= -0.01 then return "unfriendly" end
    if rel < 0.01 then return "neutral" end
    if rel < 0.10 then return "friendly" end
    if rel < 0.50 then return "member" end
    return "ally"
end
A.POWER.BANDS = BANDS

-- pure: the MD wire -> the census
function A.PowerParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") or "" end
    local c = { sec = tonumber(f("sec")) or 0, stn = tonumber(f("stn")) or 0, secs = {}, rel = {}, names = {}, vas = {} }
    for n in f("secs"):gmatch("([^%^]+)") do c.secs[#c.secs + 1] = n end
    for rec in f("rel"):gmatch("([^%^]+)") do
        local id, name, r = rec:match("^([^~]*)~([^~]*)~([^~]*)$")
        if id and id ~= "" and tonumber(r) then
            c.rel[#c.rel + 1] = { id = id, name = name, r = tonumber(r) }
            c.names[id] = name
        end
    end
    for rec in f("vas"):gmatch("([^%^]+)") do
        local v, s, vn, sn, hap, trib, ageH, vsec, vstn = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
        if v and v ~= "" then
            c.vas[#c.vas + 1] = { v = v, s = s, vname = vn, sname = sn, hap = tonumber(hap), trib = tonumber(trib),
                                  ageH = tonumber(ageH), vsec = tonumber(vsec) or 0, vstn = tonumber(vstn) or 0 }
            c.names[v] = vn
        end
    end
    return c
end

local function units(n)
    n = math.floor(tonumber(n) or 0)
    return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end
local function credits(n)
    n = math.floor(tonumber(n) or 0)
    local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return s .. " Cr"
end
local BAND_TITLE = { ally = "Allied", member = "Member standing", friendly = "Friendly", neutral = "Neutral",
                     unfriendly = "Unfriendly", enemy = "Hostile" }
local BAND_ORDER = { "ally", "member", "friendly", "neutral", "unfriendly", "enemy" }

-- pure: the census + the records -> four columns of lines { t = text, c = colour key, h = heading }
-- ctx = { st = _stratSt, svc = _service, deals = _warDeals, ledger = _ledger.rows, strat = _strat }
function A.PowerView(cen, ctx)
    ctx = ctx or {}
    local out = { own = {}, stand = {}, trade = {}, sworn = {} }
    local function add(col, t, c, h) out[col][#out[col] + 1] = { t = t, c = c or "label", h = h } end
    local names = (cen and cen.names) or {}
    local function nm(id)
        if names[id] and names[id] ~= "" then return names[id] end
        local pic = ctx.strat and ctx.strat[id]
        return realmName(type(pic) == "table" and pic.name or nil, id)
    end
    if type(cen) ~= "table" then
        for _, k in ipairs({ "own", "stand", "trade", "sworn" }) do add(k, "Reading the records...", "dim") end
        return out
    end

    -- OWNED: the engine's owner field, nothing else
    add("own", "Sectors you own", "label", true)
    if cen.sec > 0 then
        add("own", tostring(cen.sec), "value")
        for _, n in ipairs(cen.secs) do add("own", n, "value") end
        if cen.sec > #cen.secs then add("own", "and " .. (cen.sec - #cen.secs) .. " more", "dim") end
    else
        add("own", "None.", "dim")
    end
    add("own", "Stations you own", "label", true)
    add("own", (cen.stn > 0) and tostring(cen.stn) or "None.", (cen.stn > 0) and "value" or "dim")
    add("own", "A sector is yours when the engine names you its owner. Trade, friendship and oaths never make it so.", "dim")

    -- STANDING: vanilla's bands, every faction; offers on the table
    local by = {}
    for _, r in ipairs(cen.rel) do
        local b = A.PowerBand(r.r)
        if b then by[b] = by[b] or {}; by[b][#by[b] + 1] = r end
    end
    for _, b in ipairs(BAND_ORDER) do
        local L = by[b]
        if L and #L > 0 then
            table.sort(L, function(p, q) return p.r > q.r end)
            add("stand", BAND_TITLE[b], "label", true)
            for _, r in ipairs(L) do add("stand", realmName(r.name, r.id), (b == "ally" or b == "member") and "good" or ((b == "enemy") and "bad" or "value")) end
        end
    end
    local st = ctx.st
    local offers = {}
    if type(st) == "table" then
        if type(st.peace) == "table" and type(st.peace.player) == "table" then
            for fac in pairs(st.peace.player) do offers[#offers + 1] = "Your offer of peace is before the " .. nm(fac) .. " leadership." end
        end
        if type(st.peace) == "table" then
            for fac, t in pairs(st.peace) do
                local o = fac ~= "player" and type(t) == "table" and t.player
                if type(o) == "table" then
                    offers[#offers + 1] = nm(fac) .. " offers you peace" .. ((o.amount and o.payer == "player") and (" if you pay " .. credits(o.amount)) or "") .. "."
                end
            end
        end
        if type(st.assoc) == "table" then   -- #788 the commander's proposals of protection, carried to a leadership
            for fac, o in pairs(st.assoc) do
                if type(o) == "table" and o.carried then offers[#offers + 1] = "Your proposal of protection is before the " .. nm(fac) .. " leadership." end
            end
        end
        if type(st.alliance) == "table" then
            for fac, t in pairs(st.alliance) do
                if type(t) == "table" and t.player then offers[#offers + 1] = nm(fac) .. " has offered you an alliance." end
            end
        end
    end
    if #offers > 0 then
        table.sort(offers)
        add("stand", "On the table", "label", true)
        for _, o in ipairs(offers) do add("stand", o, "npc") end
    end
    if #cen.rel == 0 then add("stand", "No standing on record.", "dim") end

    -- TRADE: contracts done, warship deals, money through our dealings - per counterparty
    local facs, seen = {}, {}
    local svc = (type(ctx.svc) == "table" and type(ctx.svc.fac) == "table") and ctx.svc.fac or {}
    local deals = type(ctx.deals) == "table" and ctx.deals or {}
    for fac in pairs(svc) do if not seen[fac] then seen[fac] = true; facs[#facs + 1] = fac end end
    for fac, L in pairs(deals) do if type(L) == "table" and #L > 0 and not seen[fac] then seen[fac] = true; facs[#facs + 1] = fac end end
    local sup = type(ctx.supply) == "table" and ctx.supply or {}   -- #787 standing supply contracts
    for _, c in ipairs(sup) do if type(c) == "table" and c.fac and not seen[c.fac] then seen[c.fac] = true; facs[#facs + 1] = c.fac end end
    table.sort(facs, function(p, q) return nm(p) < nm(q) end)
    for _, fac in ipairs(facs) do
        local head = #out.trade + 1   -- #793c the heading is kept only if a line follows it (live: an empty HATIKVAH heading)
        add("trade", nm(fac), "label", true)
        local s = svc[fac]
        if type(s) == "table" and ((s.completed or 0) + (s.failed or 0)) > 0 then
            add("trade", "Contracts: " .. (s.completed or 0) .. " done" .. (((s.failed or 0) > 0) and (", " .. s.failed .. " failed") or ""), "value")
            local r = type(s.recent) == "table" and s.recent[1]
            if type(r) == "table" and r.title and r.title ~= "" then add("trade", "Last: " .. tostring(r.title) .. " (" .. tostring(r.outcome) .. ")", "dim") end
        end
        local sold, gifts, total = 0, 0, 0
        for _, d in ipairs(deals[fac] or {}) do
            if type(d) == "table" then
                if d.kind == "gift" then gifts = gifts + 1 else sold = sold + 1; total = total + (tonumber(d.price) or 0) end
            end
        end
        if sold > 0 then add("trade", "Warships sold to them: " .. sold .. " deal" .. ((sold > 1) and "s" or "") .. ", " .. credits(total), "value") end
        if gifts > 0 then add("trade", "Warships given: " .. gifts, "value") end
        for _, c in ipairs(sup) do
            if type(c) == "table" and c.fac == fac then
                local rec = ((c.k or 0) > 0) and ((c.met or 0) .. " of " .. c.k .. " hours met" .. (((c.short or 0) > 0) and (", " .. c.short .. " short") or "")) or nil
                if c.state == "active" then
                    add("trade", "Supplying " .. tostring(c.wname) .. " to " .. tostring(c.sname) .. ": hour " .. ((c.k or 0) + 1) .. " of " .. (c.hours or 0)
                        .. ", " .. units(c.cur) .. " of " .. units((c.need ~= nil) and math.min(c.per, math.max(0, c.need)) or c.per) .. " delivered"
                        .. ((c.need ~= nil and c.need < c.per) and " (they need less now)" or "") .. (rec and ("; " .. rec) or ""), "value")
                else
                    add("trade", "Supplied " .. tostring(c.wname) .. " to " .. tostring(c.sname) .. ": " .. (rec or "no hours closed") .. " - " .. tostring(c.ended),
                        (c.state == "broken") and "bad" or "dim")
                end
                if (c.paid or 0) > 0 or (c.owed or 0) > 0 then
                    add("trade", "Premium received " .. credits(c.paid or 0) .. (((c.owed or 0) > 0) and (", still owed " .. credits(c.owed)) or ""), "dim")
                end
            end
        end
        if #out.trade == head then table.remove(out.trade) end
    end
    local rows = type(ctx.ledger) == "table" and ctx.ledger or {}
    if #rows > 0 then
        local inn, outt, who, order = 0, 0, {}, {}
        for _, r in ipairs(rows) do
            local d = tonumber(r.d) or 0
            if d > 0 then inn = inn + d else outt = outt - d end
            local k = (r.who and r.who ~= "") and r.who or "(no counterparty)"
            if not who[k] then who[k] = { i = 0, o = 0 }; order[#order + 1] = k end
            if d > 0 then who[k].i = who[k].i + d else who[k].o = who[k].o - d end
        end
        add("trade", "Money through your dealings", "label", true)
        add("trade", "In " .. credits(inn) .. ", out " .. credits(outt) .. " (last " .. #rows .. " entries)", "value")
        table.sort(order)
        for _, k in ipairs(order) do
            add("trade", k .. ": " .. ((who[k].i > 0) and ("+" .. credits(who[k].i)) or "") .. ((who[k].i > 0 and who[k].o > 0) and ", " or "")
                .. ((who[k].o > 0) and ("-" .. credits(who[k].o)) or ""), "dim")
        end
    end
    if #out.trade == 0 then add("trade", "No contracts done and no deals made yet.", "dim") end
    add("trade", "A customer is not an ally, and a supplier owns nothing it supplies.", "dim")

    -- SWORN: voluntary associations, each with the property it keeps
    local mine, over = {}, nil
    local gone = ctx.released or {}
    for _, v in ipairs(cen.vas) do
        if v.s == "player" and not gone[v.v] then mine[#mine + 1] = v elseif v.v == "player" then over = v end
    end
    if over then
        add("sworn", "You are sworn to", "label", true)
        add("sworn", tostring(over.sname), "npc")
    end
    add("sworn", "Sworn to you", "label", true)
    if #mine == 0 then add("sworn", "No faction has sworn itself to you.", "dim") end
    table.sort(mine, function(p, q) return tostring(p.vname) < tostring(q.vname) end)
    for _, v in ipairs(mine) do
        add("sworn", tostring(v.vname), "good")
        local since = (v.ageH and v.ageH >= 0) and ((v.ageH >= 24) and (math.floor(v.ageH / 24) .. " day(s)") or (v.ageH .. " hour(s)")) or nil
        add("sworn", (since and ("Sworn " .. since .. ". ") or "") .. "Tribute " .. ((AI_Influence.TributeTermsText and AI_Influence.TributeTermsText(v.trib)) or (tostring(v.trib or "?") .. "%")) .. ", from what it holds. Loyalty " .. tostring(v.hap and math.floor(v.hap) or "?") .. "/100.", "value")
        add("sworn", "Still owns its " .. v.vsec .. " sector(s) and " .. v.vstn .. " station(s).", "dim")
        local _lic = tonumber((ctx.vassals and ctx.vassals[v.v] or {}).lic)   -- #812 from the registry mirror
        if _lic and _lic > 0 then add("sworn", "Its markets and yards are open to you: " .. _lic .. " licence(s) granted by the oath.", "dim") end
        local m = type(ctx.vassals) == "table" and ctx.vassals[v.v] or nil   -- #791 the protection really given
        if m and m.home and m.guard and m.guard >= 0 then
            add("sworn", (m.guard > 0) and ("Your warships in its home, " .. m.home .. ": " .. m.guard) or ("No warships of yours in its home, " .. m.home .. "."),
                (m.guard > 0) and "good" or "bad")
        end
        local paid = 0
        for _, r in ipairs(rows) do
            if r.why == "tribute from a vassal" and r.who == v.vname and (tonumber(r.d) or 0) > 0 then paid = paid + r.d end
        end
        if paid > 0 then add("sworn", "Tribute received (recent): " .. credits(paid), "value") end
        -- #815 political sway: ask, never order (a request stands a day; their council decides)
        local _rq = A.AssocSuzReq and A.AssocSuzReq(A._stratSt, v.v, (GetCurTime and GetCurTime()) or 0)
        if _rq then
            add("sworn", (_rq.kind == "call" and "Your call to arms" or "Your counsel of peace") .. " awaits their council.", "dim")
        else
            out.sworn[#out.sworn + 1] = { t = "Call to arms", c = "label", btn = { kind = "call", v = v.v, name = tostring(v.vname) } }
            out.sworn[#out.sworn + 1] = { t = "Counsel peace", c = "label", btn = { kind = "peace", v = v.v, name = tostring(v.vname) } }
        end
        out.sworn[#out.sworn + 1] = { t = "Release from the oath", c = "label", btn = { kind = "release", v = v.v, name = tostring(v.vname) } }   -- #794
    end
    add("sworn", "An oath binds a faction's policy, not its property. It may still refuse you, and it may leave.", "dim")
    return out
end

if RegisterEvent then
    RegisterEvent("AIChat.power", function(_, param)
        A._power.cen = A.PowerParse(param)
        A._power.released = nil   -- #801 the census is the truth again
        local c = A._power.cen
        log("POWER census: " .. c.sec .. " sector(s), " .. c.stn .. " station(s), " .. #c.rel .. " standings, " .. #c.vas .. " oath(s)")
        local hub = rawget(_G, "AIC_Hub_Menu")
        if hub and hub.tab == "POWER" and hub.refresh then pcall(hub.refresh) end
    end)
end

-- ---------------------------------------------------------------- the tab
local function draw(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local TOK, Helper = K.TOK, rawget(_G, "Helper")
    -- #893 POWER > YOUR ACCOUNT: aic_account.lua draws the sub-view strip and, when it is chosen, the account page
    if A.AcctStrip then local ok, dy, done = pcall(A.AcctStrip, frame, x, y, w, h); if ok and done then return end; if ok and tonumber(dy) then y, h = y + dy, h - dy end end
    local now = (GetCurTime and GetCurTime()) or 0
    if now - (A._power.asked or -1000) > A.POWER.ASK_S then
        A._power.asked = now
        pcall(function() AddUITriggeredEvent("ai_influence", "power_census") end)   -- GEMINI UI-EVENT-2ARG-1 (#200)
    end
    if A.ServiceHydrate then pcall(A.ServiceHydrate) end
    if A.LedgerHydrate then pcall(A.LedgerHydrate) end
    local V = A.PowerView(A._power.cen, { st = A._stratSt, svc = A._service, deals = A._warDeals,
                                         ledger = A._ledger and A._ledger.rows, strat = A._strat,
                                         supply = A._supply and A._supply.list, vassals = A._vassals, released = A._power.released })
    local COLS = { { "own", "Owned" }, { "stand", "Standing" }, { "trade", "Trade" }, { "sworn", "Sworn" } }
    local gap = Helper.scaleX(16)
    local cw = math.floor((w - gap * 3) / 4)
    for i, col in ipairs(COLS) do
        local t = frame:addTable(1, { tabOrder = K.nextTab(), x = x + (i - 1) * (cw + gap), y = y, width = cw,
                                      maxVisibleHeight = h, highlightMode = "off",
                                      backgroundID = "solid", backgroundColor = TOK.panel })
        local r = t:addRow(false, { bgColor = TOK.header })
        r[1]:createText("  " .. string.upper(col[2]), { color = TOK.heading, fontsize = K.font(12) })
        for _, L in ipairs(V[col[1]]) do
            local rr = t:addRow(L.btn ~= nil, {})
            if L.btn and (L.btn.kind == "call" or L.btn.kind == "peace") then
                -- #815 a request is not destructive: one click asks
                rr[1]:createButton({ active = true }):setText(K.ascii(L.t), { halign = "center" })
                rr[1].handlers.onClick = function()
                    if A.AssocSuzerainRequest then pcall(A.AssocSuzerainRequest, L.btn.v, L.btn.kind) end
                    hub.refresh()
                end
            elseif L.btn then
                -- #794 the commander releases a vassal: their own act, behind an explicit CONFIRM (the Officer Corps pattern)
                local pend = A._power.pend
                if pend and pend.v == L.btn.v then
                    rr[1]:createButton({ active = true, bgColor = TOK.bad }):setText("CONFIRM: release " .. K.ascii(L.btn.name), { halign = "center" })
                    rr[1].handlers.onClick = function()
                        A._power.pend = nil
                        pcall(function() AddUITriggeredEvent("ai_influence", "pol_release", { v = L.btn.v, mode = "peaceful" }) end)
                        log("RELEASE " .. tostring(L.btn.v) .. " from the oath - the commander's own act")
                        -- #801 live: the column kept showing the released realm (and a fresh Release control) until the next
                        -- 10 s census; it is struck from the view now and the census is asked again at once
                        A._power.released = A._power.released or {}
                        A._power.released[L.btn.v] = true
                        A._power.asked = -1000
                        hub.refresh()
                    end
                else
                    rr[1]:createButton({ active = true }):setText(K.ascii(L.t), { halign = "center" })
                    rr[1].handlers.onClick = function() A._power.pend = { v = L.btn.v }; hub.refresh() end
                end
            elseif L.h then
                rr[1]:createText(K.ascii(string.upper(L.t)), { color = TOK.label, fontsize = K.font(10) })
            else
                rr[1]:createText(K.ascii(L.t), { color = TOK[L.c] or TOK.label, wordwrap = true })
            end
        end
    end
end

if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.POWER = draw
    log("POWER tab registered")
else
    log("POWER tab NOT registered - the hub is not loaded")
end
log("aic_power.lua loaded")
