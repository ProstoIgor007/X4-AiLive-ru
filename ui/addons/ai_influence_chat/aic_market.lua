-- aic_market.lua - MARKET-READ-1 (Ken 2026-11-12, approved: "yes for stations you know in her own sector"). Live 598: asked "what
-- goods are on sale in this sector right now?" your own captain said "I have no live market data" while the engine had 16 live
-- sell offers at known stations for her ship; trading by conversation was a guessing game.
--   WHAT   the engine's live offers at stations you KNOW in the sector her ship is in: the cheapest seller of each ware, and
--          the best buyer for each ware she carries. It is what her own trade computer shows - nothing beyond her sector,
--          nothing at a station you have not discovered, never your own stations.
--   HOW    MD reads them on request while her channel is open (md ai_influence_hotkey Market_read) and sends them here; when
--          your line asks about buying, selling, prices or goods, the list rides on that line (aic_providers.lua), first.
--   NEVER  changes an order, a price or the dice. A purchase or sale is still judged by the dock.
-- SETTINGS > ECONOMIC > MARKETS "Your captains read the local market" ON* / OFF (OFF: nothing is read, nothing is attached).
-- No model call of its own; runtime only, nothing saved. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][MARKET] " .. tostring(m)) end end
local function s(v) return tostring(v == nil and "" or v) end

A.MARKET = A.MARKET or {}
if A.MARKET.read == nil then A.MARKET.read = true end
-- maxRows = offers of each kind put on a line; staleS = game seconds after which a read is no longer offered as current
A.MARKET_K = { maxRows = 14, staleS = 600 }
local K = A.MARKET_K
A._market = A._market or { ship = "", sector = "", sells = {}, buys = {}, t = -1 }

local function grouped(v)
    local n = tonumber(v)
    if not n then return s(v) end
    local str, neg = tostring(math.floor(math.abs(n) + 0.5)), n < 0
    local out = str:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (neg and "-" or "") .. out
end

-- pure: MD's event -> { ship, sector, sells = { { ware, sname, stn, price, amt } }, buys = { { ware, sname, stn, price, amt, have } } }
-- rows are ware~station~code~price~amount[~aboard], joined by ^. A row with a missing field is dropped, never guessed.
function A.MarketParse(param)
    local p = s(param)
    local function field(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") or "" end
    local function rows(txt, n)
        local out = {}
        for rec in s(txt):gmatch("([^%^]+)") do
            local f = {}
            for part in (rec .. "~"):gmatch("([^~]*)~") do f[#f + 1] = part end
            if #f == n and f[1] ~= "" and f[2] ~= "" and tonumber(f[4]) and tonumber(f[5]) and (n == 5 or tonumber(f[6])) then
                out[#out + 1] = { ware = f[1], sname = f[2], stn = f[3], price = tonumber(f[4]), amt = tonumber(f[5]), have = tonumber(f[6]) }
            end
        end
        return out
    end
    local sells, buys = rows(field("sells"), 5), rows(field("buys"), 6)
    table.sort(sells, function(a, b) if a.ware ~= b.ware then return a.ware < b.ware end return a.price < b.price end)
    table.sort(buys, function(a, b) if a.ware ~= b.ware then return a.ware < b.ware end return a.price > b.price end)
    return { ship = field("ship"), sector = field("sector"), sells = sells, buys = buys }
end

-- pure: does the line ask about the market? (buying, selling, prices, goods - the words a trade question is made of)
local WORDS = { " buy ", " buying ", " buys ", " purchase ", " sell ", " selling ", " sells ", " sale ", " price ", " prices ", " priced ",
    " cost ", " costs ", " cheap ", " cheapest ", " market ", " markets ", " goods ", " wares ", " ware ", " cargo ", " trade ", " trading ",
    " stock ", " offer ", " offers ", " profit ", " demand " }
-- RU: the same test for Russian trade words (MarketAsks lowercases the text and pads it with spaces)
for _, w in ipairs({ " куп", " покуп", " прода", " цен", " стоим", " дешев", " дёшев", " рын", " товар", " груз", " торг",
    " запас", " предлож", " прибыл", " спрос", " ассортимент", " скол" }) do WORDS[#WORDS + 1] = w end
function A.MarketAsks(text)
    local q = " " .. s(text):lower():gsub("[%p]", " ") .. " "
    for _, w in ipairs(WORDS) do if q:find(w, 1, true) then return true end end
    return false
end

-- pure: the list as it rides on the player's line -> string | nil. Only for the ship it was read for, only while it is current,
-- only when the line asks. A ware the line names comes first; the rest fill up to the cap, and what was left off is counted.
function A.MarketFacts(state, shipCode, text, nowS, on)
    if on == false or type(state) ~= "table" or not A.MarketAsks(text) then return nil end
    if s(shipCode) == "" or s(state.ship) ~= s(shipCode) then return nil end
    local age = (tonumber(nowS) or 0) - (tonumber(state.t) or -1e9)
    if age < 0 or age > K.staleS then return nil end
    local q = " " .. s(text):lower():gsub("[%p]", " ") .. " "
    local function pick(list)
        local named, rest = {}, {}
        for _, r in ipairs(list or {}) do
            if q:find(" " .. s(r.ware):lower() .. " ", 1, true) then named[#named + 1] = r else rest[#rest + 1] = r end
        end
        local out = {}
        for _, r in ipairs(named) do if #out < K.maxRows then out[#out + 1] = r end end
        for _, r in ipairs(rest) do if #out < K.maxRows then out[#out + 1] = r end end
        return out, #(list or {}) - #out
    end
    local sells, moreS = pick(state.sells)
    local buys, moreB = pick(state.buys)
    local parts = {}
    if #sells > 0 then
        local t = {}
        for _, r in ipairs(sells) do t[#t + 1] = r.ware .. " at " .. r.sname .. " (" .. r.stn .. "), " .. grouped(r.price) .. " Cr each, " .. grouped(r.amt) .. " in stock" end
        parts[#parts + 1] = "ON SALE, the cheapest seller of each ware: " .. table.concat(t, "; ") .. ((moreS > 0) and ("; and " .. moreS .. " more wares not listed") or "")
    else
        parts[#parts + 1] = "ON SALE: nothing at any station you know here"
    end
    if #buys > 0 then
        local t = {}
        for _, r in ipairs(buys) do t[#t + 1] = r.ware .. " (" .. grouped(r.have) .. " aboard) at " .. r.sname .. " (" .. r.stn .. "), " .. grouped(r.price) .. " Cr each, wants " .. grouped(r.amt) end
        parts[#parts + 1] = "WHO BUYS WHAT YOU CARRY, the best price for each ware: " .. table.concat(t, "; ") .. ((moreB > 0) and ("; and " .. moreB .. " more not listed") or "")
    end
    return "YOUR TRADE COMPUTER, " .. s(state.sector) .. ", stations the commander knows, read " .. ((age < 90) and "just now" or (math.floor(age / 60) .. " minutes ago"))
        .. ": " .. table.concat(parts, ". ") .. ". This is all your trade computer shows: answer from it, and name no ware, station, price or amount"
        .. " that is not on it. It shows nothing outside this sector"
end

-- live: the facts for this conversation's line (aic_providers.lua), and a fresh read asked for the next one
function A.MarketFactsFor(ctx, text)
    if A.MARKET.read == false or type(ctx) ~= "table" then return nil end
    local f = A.MarketFacts(A._market, ctx.npc_shipid, text, (A.GameSeconds and A.GameSeconds()) or 0, A.MARKET.read)
    if A.MarketAsks(text) then A.MarketAskRead() end   -- the next line is answered from a newer read
    return f
end
function A.MarketAskRead()
    if A.MARKET.read == false then return false end
    pcall(function() AddUITriggeredEvent("ai_influence", "market_read") end)   -- GEMINI UI-EVENT-2ARG-1 (#200)
    return true
end
function A.MarketOnRead(param)
    local m = A.MarketParse(param)
    m.t = (A.GameSeconds and A.GameSeconds()) or 0
    A._market = m
    log("READ " .. s(m.ship) .. " in " .. s(m.sector) .. ": " .. #m.sells .. " ware(s) on sale, " .. #m.buys .. " buyer(s) for her cargo")
end
-- a channel opened to one of your own: ask for her trade computer's picture (anyone else: nothing is read)
function A.MarketOnOpen(param)
    local p = s(param)
    local fac = p:match("|real_facid=([^|]*)") or ""
    if fac == "player" and A.MARKET.read ~= false then A.MarketAskRead() end
end

if RegisterEvent then
    RegisterEvent("AIChat.market", function(_, p) local ok, e = pcall(A.MarketOnRead, p); if not ok then log("read failed: " .. tostring(e)) end end)
    RegisterEvent("AIChat.open", function(_, p) pcall(A.MarketOnOpen, p) end)
end

log("aic_market.lua loaded (read " .. s(A.MARKET.read ~= false) .. ")")
