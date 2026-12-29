-- aic_power_board.lua - UI-23 THE POWER BOARD, the facts (pure; powerboardgate). The approved "AiLive UI - Every Screen"
-- canvas, Power board, POWER view (YOUR ACCOUNT keeps aic_account.lua's page):
--   HOW YOU MEASURE UP  you, then every realm you have met: territory / stations / economy / military in PUBLIC BANDS (the
--                       census, aic_strategy.lua A._strat; economy is the realm's income by aic_treasury.lua's own measure -
--                       live, no realm has an account of its own), exact figures for you alone, never a grand total; what business you
--                       have with each (war, oaths, offers, contracts, warships, supply, money through your dealings)
--   YOUR STATIONS       each station's own account against the budget it asks for, and who manages it (the engine, read live)
--   TRADE BY CAUSE      the last 24 h of AiLive's money rows by cause (aic_account.lua A.AcctView, the same sums as the account)
--   ASSOCIATIONS        the oaths and the offers on the table (aic_power.lua's census, aic_strategy.lua's offers)
-- A realm you have not met is counted, never named or measured (fog of war). Nothing here is computed from anything else:
-- territory is the engine's owner field, economy the income its stations, sectors and yards earn, military its M/L/XL warships.
-- Your money is not that measure: it is shown exactly, with no bar against theirs.
-- ASCII only in every literal (#422).

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.PWRB = A.PWRB or { look = 1 }
local P = A.PWRB
-- the band words, level 0 (none) to 4; a level is a fifth of the largest realm's figure or more, never the figure itself
P.WORDS = {
    sec = { [0] = "none", "small", "modest", "large", "vast" },
    stn = { [0] = "none", "few", "some", "many", "very many" },
    eco = { [0] = "none", "weak", "modest", "strong", "dominant" },
    mil = { [0] = "none", "small", "modest", "large", "overwhelming" },
}
P.KINDS = { "sec", "stn", "eco", "mil" }

local function s(x) return tostring(x == nil and "" or x) end

-- pure: a credit sum, short ("54.3M", "2.41M", "840k", "312")
function A.PowerBoardShort(n)
    n = tonumber(n)
    if not n then return "?" end
    local a, sign = math.abs(n), (n < 0) and "-" or ""
    if a >= 1e9 then return sign .. string.format("%.1fB", a / 1e9) end
    if a >= 1e7 then return sign .. string.format("%.1fM", a / 1e6) end
    if a >= 1e6 then return sign .. string.format("%.2fM", a / 1e6) end
    if a >= 1e4 then return sign .. string.format("%dk", math.floor(a / 1e3 + 0.5)) end
    return sign .. string.format("%d", math.floor(a + 0.5))
end
local short = A.PowerBoardShort

-- pure: the band of v against the largest figure seen (0..4); nil when the figure is unknown
function A.PowerBoardLevel(v, max)
    v, max = tonumber(v), tonumber(max)
    if not v or v < 0 then return nil end
    if v == 0 then return 0 end
    if not max or max <= 0 then return 1 end
    local r = v / max
    if r >= 0.75 then return 4 elseif r >= 0.45 then return 3 elseif r >= 0.2 then return 2 end
    return 1
end

-- vanilla's relation bands (aic_power.lua A.PowerBand), with the colour a row's name takes
local BAND_COL = { ally = "good", member = "good", friendly = "accent", neutral = "value", unfriendly = "warn", enemy = "bad" }

-- pure: what business you have with a realm - a short list of { t, col }, "no business" when there is none
-- ctx = { band, vas, released, st, svc, deals, supply, ledger } (aic_power.lua's own stores)
function A.PowerBoardBusiness(fac, name, ctx)
    ctx = ctx or {}
    local out = {}
    local function add(t, col) out[#out + 1] = { t = t, col = col or "value" } end
    if ctx.band == "enemy" then add("at war with you", "bad") end
    local gone = ctx.released or {}
    for _, v in ipairs(ctx.vas or {}) do
        if type(v) == "table" then
            if v.v == fac and v.s == "player" and not gone[fac] then add("sworn to you", "good") end
            if v.v == "player" and v.s == fac then add("you are sworn to them", "accent") end
        end
    end
    local st = ctx.st
    if type(st) == "table" then
        if type(st.peace) == "table" then
            if type(st.peace.player) == "table" and st.peace.player[fac] then add("your offer of peace is before them", "warn") end
            local t = st.peace[fac]
            if type(t) == "table" and type(t.player) == "table" then add("they offer you peace", "warn") end
        end
        if type(st.alliance) == "table" and type(st.alliance[fac]) == "table" and st.alliance[fac].player then add("they offer you an alliance", "good") end
        if type(st.assoc) == "table" and type(st.assoc[fac]) == "table" and st.assoc[fac].carried then add("your proposal of protection is before them", "warn") end
    end
    local sv = type(ctx.svc) == "table" and ctx.svc[fac]
    if type(sv) == "table" and (tonumber(sv.completed) or 0) > 0 then
        add(sv.completed .. ((sv.completed == 1) and " contract done" or " contracts done"), "value")
    end
    local sold = 0
    for _, d in ipairs(type(ctx.deals) == "table" and ctx.deals[fac] or {}) do
        if type(d) == "table" and d.kind ~= "gift" then sold = sold + 1 end
    end
    if sold > 0 then add(sold .. ((sold == 1) and " warship sold to them" or " warships sold to them"), "value") end
    for _, c in ipairs(ctx.supply or {}) do
        if type(c) == "table" and c.fac == fac and c.state == "active" then add("you supply them " .. s(c.wname), "value") end
    end
    local net, any = 0, false
    for _, r in ipairs(ctx.ledger or {}) do
        if type(r) == "table" and name and name ~= "" and r.who == name then net = net + (tonumber(r.d) or 0); any = true end
    end
    if any and net ~= 0 then add(((net > 0) and "+" or "") .. short(net) .. " Cr through your dealings", (net > 0) and "good" or "bad") end
    if #out == 0 then add("no business", "dim") end
    return out
end

-- pure: the realms table. strat = { [fac] = census picture } (fc, sec, stations, treas, relp, name); known(fac) -> true when
-- you have met them; you = { sec, stn, money, war } (nil = not read yet); bizOf(fac, pic) -> PowerBoardBusiness list;
-- bandOf(rel) -> vanilla band; econ(pic) -> the realm's income (aic_treasury.lua TreasuryIncome). -> rows (you first, then
-- the realms you know by their standing with you), unmet (a count)
function A.PowerBoardRealms(strat, known, you, bizOf, bandOf, nameOf, econ)
    local function eco(p) if econ then local ok, v = pcall(econ, p); if ok and tonumber(v) then return tonumber(v) end end; return nil end
    local max = { sec = 0, stn = 0, eco = 0, mil = 0 }
    local function upd(k, v) v = tonumber(v); if v and v > max[k] then max[k] = v end end
    for fac, p in pairs(type(strat) == "table" and strat or {}) do
        if type(p) == "table" and fac ~= "player" then upd("sec", p.sec); upd("stn", p.stations); upd("eco", eco(p)); upd("mil", p.fc) end
    end
    if type(you) == "table" then upd("sec", you.sec); upd("stn", you.stn); upd("mil", you.war) end   -- your money is not their measure
    local rows, unmet = {}, 0
    if type(you) == "table" then
        local function exact(k, v, one, many)
            v = tonumber(v)
            if not v then return { t = "...", lvl = nil } end
            if k == "eco" then return { t = short(v) .. " Cr", lvl = nil, exact = true } end
            return { t = v .. " " .. ((v == 1) and one or many), lvl = A.PowerBoardLevel(v, max[k]), exact = true }
        end
        rows[1] = { fac = "player", name = "You", you = true, col = "good",
                    cells = { exact("sec", you.sec, "sector", "sectors"), exact("stn", you.stn, "station", "stations"),
                              exact("eco", you.money), exact("mil", you.war, "warship", "warships") },
                    biz = { { t = "yours", col = "good" } } }
    end
    local list = {}
    for fac, p in pairs(type(strat) == "table" and strat or {}) do
        if type(p) == "table" and fac ~= "player" then
            if known and known(fac) == true then list[#list + 1] = { fac = fac, p = p } else unmet = unmet + 1 end
        end
    end
    table.sort(list, function(a, b)
        local ra, rb = tonumber(a.p.relp) or 0, tonumber(b.p.relp) or 0
        if ra ~= rb then return ra > rb end
        return s(a.fac) < s(b.fac)
    end)
    for _, e in ipairs(list) do
        local p = e.p
        local nm = (nameOf and nameOf(e.fac, p.name)) or s(p.name)
        local band = bandOf and bandOf(p.relp) or nil
        local cells = {}
        for i, k in ipairs(P.KINDS) do
            local v = ({ sec = p.sec, stn = p.stations, eco = eco(p), mil = p.fc })[k]
            local lvl = A.PowerBoardLevel(v, max[k])
            cells[i] = { t = (lvl == nil) and "unknown" or P.WORDS[k][lvl], lvl = lvl }
        end
        rows[#rows + 1] = { fac = e.fac, name = nm, col = BAND_COL[band or ""] or "value", band = band, cells = cells,
                            biz = bizOf and bizOf(e.fac, p, band) or {} }
    end
    return rows, unmet
end

-- pure: your stations' own books. list = { { name, code, sector, money, need, mgr } } (the engine's reads; nil = unread; need
-- is vanilla's estimated budget: production + supply + trade wares, menu_playerinfo.lua)
-- -> rows { name, code, sector, mgr, funds, need, note, col }, by name
function A.PowerBoardStations(list)
    local out = {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" then
            local money, need = tonumber(e.money), tonumber(e.need)
            local r = { name = s(e.name), code = s(e.code), sector = s(e.sector),
                        mgr = (e.mgr and e.mgr ~= "") and ("Manager " .. s(e.mgr)) or "No manager - it does not trade on its own",
                        funds = money and (short(money) .. " Cr") or "?", need = need and (short(need) .. " Cr") or "?" }
            if money and need and need > 0 and money < need then
                r.note, r.col = "Short of its budget by " .. short(need - money) .. " Cr - it buys less until the account is topped up", "warn"
            elseif money and need and need <= 0 then
                r.note, r.col = "It asks for no budget - it buys nothing on its own account", "dim"
            elseif money and need then
                r.note, r.col = "Within its budget", "good"
            else
                r.note, r.col = "Its account could not be read", "dim"
            end
            out[#out + 1] = r
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- pure: the last 24 h by cause. causes = A.AcctView(...).causes ({ k, title, d24, n24 }); rows = the live money rows; causeOf(r)
-- -> its key; detail(r) -> its words; now, day in game seconds. -> { title, amt, d, what, n } by size, the causes with rows
function A.PowerBoardTrade(causes, rows, causeOf, detail, rowT, now, day)
    local last = {}
    now, day = tonumber(now) or 0, tonumber(day) or 86400
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
        if type(r) == "table" and (tonumber(r.d) or 0) ~= 0 then
            local t = rowT and rowT(r) or tonumber(r.t) or 0
            if t > now - day then
                local k = causeOf and causeOf(r) or "other"
                if not last[k] or t >= last[k].t then last[k] = { t = t, r = r } end
            end
        end
    end
    local out = {}
    for _, c in ipairs(type(causes) == "table" and causes or {}) do
        if type(c) == "table" and (tonumber(c.n24) or 0) > 0 then
            local d = tonumber(c.d24) or 0
            local l = last[c.k]
            out[#out + 1] = { k = c.k, title = s(c.title), d = d, amt = ((d > 0) and "+" or "") .. short(d) .. " Cr", n = tonumber(c.n24) or 0,
                              what = l and detail and detail(l.r) or nil }
        end
    end
    table.sort(out, function(a, b) if math.abs(a.d) ~= math.abs(b.d) then return math.abs(a.d) > math.abs(b.d) end; return a.title < b.title end)
    return out
end

-- pure: the associations - your oath, each realm sworn to you (with what you may ask of it), and the offers on the table.
-- cen = aic_power.lua's census (vas), st = the strategy state (offers), terms(trib) -> words, reqOf(fac) -> a pending request
-- or nil. -> rows { who, state, col, what, last, fac, asks = { "call", "peace" }, release }
function A.PowerBoardAssoc(cen, st, released, nameOf, terms, reqOf)
    local out = {}
    local gone = released or {}
    local function nm(id, fallback) return (nameOf and nameOf(id, fallback)) or s(fallback ~= nil and fallback or id) end
    local mine = {}
    for _, v in ipairs(type(cen) == "table" and cen.vas or {}) do
        if type(v) == "table" then
            if v.v == "player" then
                out[#out + 1] = { who = nm(v.s, v.sname), state = "YOUR LIEGE", col = "accent", fac = v.s,
                                  what = "You are sworn to them. The oath binds your policy, not your property." }
            elseif v.s == "player" and not gone[v.v] then mine[#mine + 1] = v end
        end
    end
    table.sort(mine, function(a, b) return s(a.vname) < s(b.vname) end)
    for _, v in ipairs(mine) do
        local since = (tonumber(v.ageH) and v.ageH >= 0) and ((v.ageH >= 24) and ("sworn " .. math.floor(v.ageH / 24) .. " day(s) ago") or ("sworn " .. v.ageH .. " hour(s) ago")) or nil
        local req = reqOf and reqOf(v.v) or nil
        out[#out + 1] = { who = nm(v.v, v.vname), state = "SWORN TO YOU", col = "good", fac = v.v,
                          what = "Tribute " .. ((terms and terms(v.trib)) or (s(v.trib) .. "%")) .. ", from what it holds. Loyalty "
                              .. (tonumber(v.hap) and math.floor(v.hap) or "?") .. "/100. It keeps its " .. (tonumber(v.vsec) or 0) .. " sector(s) and "
                              .. (tonumber(v.vstn) or 0) .. " station(s).",
                          last = req and ((req.kind == "call") and "Your call to arms awaits their council." or "Your counsel of peace awaits their council.") or since,
                          asks = (not req) and { "call", "peace" } or {}, release = true }
    end
    local offers = {}
    if type(st) == "table" then
        if type(st.alliance) == "table" then
            for fac, t in pairs(st.alliance) do
                if type(t) == "table" and t.player then offers[#offers + 1] = { who = nm(fac), state = "OFFERS ALLIANCE", col = "good", fac = fac, what = "They have offered you an alliance." } end
            end
        end
        if type(st.peace) == "table" then
            for fac, t in pairs(st.peace) do
                local o = fac ~= "player" and type(t) == "table" and t.player
                if type(o) == "table" then
                    offers[#offers + 1] = { who = nm(fac), state = "OFFERS PEACE", col = "warn", fac = fac,
                                            what = "They offer you peace" .. ((o.amount and o.payer == "player") and (" if you pay " .. short(o.amount) .. " Cr") or "") .. "." }
                end
            end
            if type(st.peace.player) == "table" then
                for fac in pairs(st.peace.player) do offers[#offers + 1] = { who = nm(fac), state = "YOUR PEACE OFFER", col = "accent", fac = fac, what = "Your offer of peace is before their leadership." } end
            end
        end
        if type(st.assoc) == "table" then
            for fac, o in pairs(st.assoc) do
                if type(o) == "table" and o.carried then offers[#offers + 1] = { who = nm(fac), state = "YOUR PROPOSAL", col = "accent", fac = fac, what = "Your proposal of protection is before their leadership." } end
            end
        end
    end
    table.sort(offers, function(a, b) if a.who ~= b.who then return a.who < b.who end; return a.state < b.state end)
    for _, o in ipairs(offers) do out[#out + 1] = o end
    return out
end

if DebugError then DebugError("[AICHAT][PWRB] aic_power_board.lua loaded") end
