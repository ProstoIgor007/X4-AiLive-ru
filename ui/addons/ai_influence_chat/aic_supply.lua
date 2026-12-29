-- aic_supply.lua - #787 SPEC-4X-POWER-01 piece B: STANDING SUPPLY CONTRACTS ("verified supply contract, named buyer, actual
-- goods and terms"; "persistent actual contract delivery and paid invoice").
--
-- The manager decides: talking to the manager of a station that is not the player's, the player can propose to keep it
-- supplied. The manager is given the station's REAL buy offers (MD find_buy_offer at chat open) and decides - refuse,
-- haggle, or sign named terms: a ware the station really buys, units per hour (never more than it wants), how many hours,
-- and a premium on top of the market price that HIS faction pays for reliability. Code validates the terms against the
-- engine's offers; it never invents a need.
-- Delivery is only ever a REAL sale: MD's event_player_trade_completed (vanilla's own large-supply mission counts deliveries
-- the same way), a player-owned seller and this very station as the buyer. The engine pays the market price at the sale;
-- the premium is paid each hour the amount was met, FROM the buyer (transfer_money, capped by its real funds / treasury -
-- nothing minted), read back and written to the #784 ledger. CONSERVATION P1 (rulings check 18b): it is a debt in MD's contracts
-- ledger (Supply_pay -> Owe_signal -> Contract_pay), capped with the Faction treasuries OFF too, the buyer's reserve drawn once
-- (never for a real account that paid from itself), and what the buyer cannot pay stands and is asked again each hour. A buyer
-- whose faction keeps no treasury the census assesses (the Ministry, the Alliance, Scale Plate) signs no premium: every hour would
-- stand unpaid forever (the conservation fix review). The manager is told so; SupplyOnReply refuses it if he signs one anyway.
-- A short hour is the player's on the record; two in a row and the contract is broken.
-- War between the two ends it (Bannerlord v6.0.2 TradeAgreementSystem.OnWarDeclared); a second
-- contract for the same ware at the same station extends the first (its CreateTradeAgreement -> Extend). The buyer's
-- faction remembers the record (the #616 service line its people and councils read). Its own file: aic_uix.lua is past
-- the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][SUPPLY] " .. tostring(m)) end end

local shareChoice = A.SUPPLY and A.SUPPLY.SHARE or "buyer"
local advancesEnabled = not A.SUPPLY or A.SUPPLY.ADVANCE ~= false
local buildEnabled = not A.SUPPLY or A.SUPPLY.BUILD ~= false
A.SUPPLY = { PERIOD_S = 3600, MIN_H = 2, MAX_H = 12, PREM_MAX = 25, SHORTS = 2, UNPAID_MAX = 3, ACTIVE_MAX = 6, KEEP = 20, OFFERS = 12, IDLE = 2,
             BUILD_KEEP = 24, BUILD_SEQ_KEEP = 64,
             ON = true, SHARE = shareChoice, ADVANCE = advancesEnabled, BUILD = buildEnabled }   -- SETTINGS: signing and buyer statements are independent choices
-- CODEX SPEC4X2b: the old generated cause was not supported by a native delivery observation.
-- Normalize only that known label; preserve real delivery/debt/state data and all other end reasons.
local function normalizeLapse(c)
    if type(c) == "table" and c.state == "lapsed" and c.ended == "no longer needed - they found other supply" then
        c.ended = "no longer needed"
    end
    return c
end
local function normalizeBuild(r)
    if type(r) ~= "table" or r.mode ~= "build" then return nil end
    local bs, stn, fac, ware = tostring(r.bs or ""), tostring(r.stn or ""), tostring(r.fac or ""), tostring(r.ware or "")
    local total, value = math.floor(tonumber(r.total) or 0), math.floor(tonumber(r.value) or 0)
    if bs == "" or stn == "" or fac == "" or fac == "player" or ware == "" or total < 1 or value < 1 then return nil end
    r.bs, r.stn, r.fac, r.ware = bs, stn, fac, ware
    local snameIn, fnameIn, wnameIn = tostring(r.sname or ""), tostring(r.fname or ""), tostring(r.wname or "")
    r.sname = (snameIn ~= "" and snameIn) or "the station"
    r.fname = (fnameIn ~= "" and fnameIn) or (A.FactionName and A.FactionName(fac)) or "the buyer"
    r.wname = (wnameIn ~= "" and wnameIn) or "construction supplies"
    r.mgrseed = tostring(r.mgrseed or "")
    r.total, r.value = total, value
    r.sales = math.max(1, math.floor(tonumber(r.sales) or 1))
    r.lastAmt = math.max(1, math.floor(tonumber(r.lastAmt) or total))
    r.lastUnit = math.max(1, math.floor(tonumber(r.lastUnit) or math.floor(value / total)))
    r.firstAt = tonumber(r.firstAt) or 0
    r.lastAt = tonumber(r.lastAt) or r.firstAt
    r.lastShip = tostring(r.lastShip or "")
    return r
end
A._supply = A._supply or { list = {}, n = 0, buildList = {}, buildSeq = {}, buildSeqOrder = {} }
A._supply.buildList = A._supply.buildList or {}
A._supply.buildSeq = A._supply.buildSeq or {}
A._supply.buildSeqOrder = A._supply.buildSeqOrder or {}
for _, c in ipairs(A._supply.list) do normalizeLapse(c) end   -- an already-hydrated hot-reload cache too
A._supplyHere = A._supplyHere or nil
A._groundNow = nil   -- CODEX CONVO-GROUND-1: a reload cannot retain the previous conversation read.
local TOKEN = "aic_supply"
-- CODEX SUPPLY-TERMS-1: live-channel only; a module/UI load starts with no remembered offer. Never part of save().
local heldOffer
local function closeSupplyOffer(ctx)
    if type(ctx) ~= "table" then return end
    if ctx._supplyOffer == heldOffer then heldOffer = nil end
    ctx._supplyOffer = nil
end
local releaseTurn, releaseOffer
local replayPendingTrades, replayPendingBuildTrades

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.list, c.n = 1, A._supply.list, A._supply.n
    if type(A._supply.buildList) == "table" and #A._supply.buildList > 0 then c.buildList = A._supply.buildList end
    if type(A._supply.buildSeqOrder) == "table" and #A._supply.buildSeqOrder > 0 then c.buildSeqOrder = A._supply.buildSeqOrder end
    return A.StoreCard(TOKEN, c)
end
function A.SupplyHydrate()
    if A._supplyHydrated or not A.LoadCard then return end
    A._supplyHydrated, A._supplyBoardReady = true, false
    A.LoadCard(TOKEN, function(card, _, reason)
        if type(card) == "table" and type(card.list) == "table" then
            local mine = A._supply.list
            local mineBuild, mineSeqOrder = A._supply.buildList or {}, A._supply.buildSeqOrder or {}
            A._supply.list = {}
            for _, c in ipairs(card.list) do A._supply.list[#A._supply.list + 1] = normalizeLapse(c) end
            for _, c in ipairs(mine) do A._supply.list[#A._supply.list + 1] = normalizeLapse(c) end
            A._supply.n = math.max(tonumber(card.n) or 0, A._supply.n or 0)
            A._supply.buildList, A._supply.buildSeq, A._supply.buildSeqOrder = {}, {}, {}
            for _, rk in ipairs(type(card.buildSeqOrder) == "table" and card.buildSeqOrder or {}) do
                rk = tostring(rk or "")
                if rk ~= "" and not A._supply.buildSeq[rk] then
                    A._supply.buildSeq[rk] = true
                    A._supply.buildSeqOrder[#A._supply.buildSeqOrder + 1] = rk
                end
            end
            for _, rk in ipairs(mineSeqOrder) do
                rk = tostring(rk or "")
                if rk ~= "" and not A._supply.buildSeq[rk] then
                    A._supply.buildSeq[rk] = true
                    A._supply.buildSeqOrder[#A._supply.buildSeqOrder + 1] = rk
                end
            end
            while #A._supply.buildSeqOrder > A.SUPPLY.BUILD_SEQ_KEEP do
                local old = table.remove(A._supply.buildSeqOrder, 1)
                A._supply.buildSeq[old] = nil
            end
            for _, r in ipairs(type(card.buildList) == "table" and card.buildList or {}) do
                local nr = normalizeBuild(r)
                if nr then A._supply.buildList[#A._supply.buildList + 1] = nr end
            end
            for _, r in ipairs(mineBuild) do
                local nr = normalizeBuild(r)
                if nr then A._supply.buildList[#A._supply.buildList + 1] = nr end
            end
            while #A._supply.buildList > A.SUPPLY.BUILD_KEEP do table.remove(A._supply.buildList, 1) end
            A._supplyBoardReady = reason == "ok" or reason == "journal"
        elseif card == nil and reason == "empty" then
            A._supplyBoardReady = true
        end
        if A._supplyBoardReady then
            replayPendingTrades()
            if replayPendingBuildTrades then replayPendingBuildTrades() end
        end
        log("supply contracts restored: " .. #A._supply.list)
    end)
end

local function credits(n)
    n = math.floor(tonumber(n) or 0)
    local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return ((n < 0) and "-" or "") .. s .. " Cr"
end
local function units(n)
    n = math.floor(tonumber(n) or 0)
    return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end
local function now() return (A.GameSeconds and A.GameSeconds()) or 0 end

-- pure: MD's wire for the station at hand -> { stn, sname, fac, fname, offers = { {ware, wname, amt, unit} }, bsid, bsactive, bsoffers } or nil
function A.SupplyHereParse(param)
    local p = tostring(param or "")
    local function f(k) return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") or "" end
    if f("stn") == "" or f("fac") == "" or f("fac") == "player" then return nil end
    local h = { stn = f("stn"), sname = f("sname"), fac = f("fac"), fname = f("fname"), seed = f("seed"), offers = {},
                bsid = f("bsid"), bsactive = f("bsactive") == "1", bsoffers = {} }
    for rec in f("offers"):gmatch("([^%^]+)") do
        local w, wn, amt, unit, lvl, src, oth, srck = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
        if not w then w, wn, amt, unit, lvl = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$") end
        if not w then w, wn, amt, unit = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)$") end
        if w and w ~= "" and tonumber(amt) and tonumber(amt) > 0 then
            h.offers[#h.offers + 1] = { ware = w, wname = wn, amt = math.floor(tonumber(amt)), unit = tonumber(unit) or 0, lvl = tonumber(lvl),
                src = tonumber(src) or -1, oth = tonumber(oth) or -1, srck = tonumber(srck) or -1 }
        end
    end
    for rec in f("bsoffers"):gmatch("([^%^]+)") do
        local w, wn, amt, unit = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
        if w and w ~= "" and tonumber(amt) and tonumber(amt) > 0 and (tonumber(unit) or 0) > 0 then
            h.bsoffers[#h.bsoffers + 1] = { ware = w, wname = (wn ~= "" and wn or w),
                amt = math.floor(tonumber(amt)), unit = math.floor(tonumber(unit)) }
        end
    end
    return h
end

local BUILD_WORDS = { "build storage", "buildstorage", "building supplies", "construction", "expansion", "building materials", "module", "project" }
function A.SupplyBuildAsked(said, here)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, w in ipairs(BUILD_WORDS) do if t:find(w, 1, true) then return true end end
    if type(here) == "table" and #(here.bsoffers or {}) > 0 and A.SupplyAsked(said, here) then return true end
    return false
end

-- pure: is the player talking about supplying the station?
local WORDS = { "supply", "supplies", "contract", "deliver", "provide", "standing order", "regular", "every hour", "per hour",
                "keep you stocked", "sell you", "what do you need", "what do you buy", "shortage", "short of",
                -- #821c asked plainly ("which wares does your station buy", "what does it need most") he was given no facts and
                -- invented "refined Argon" - in a letter and face to face alike. Any question about what the station buys or needs.
                " buy", "buying", "purchase", " need", "wares", "demand", "in stock", "price" }
function A.SupplyAsked(said, here)
    local t = " " .. tostring(said or ""):lower() .. " "
    for _, w in ipairs(WORDS) do if t:find(w, 1, true) then return true end end
    -- CODEX GROUND-663: a supplier/second-source pitch needs a named real buy offer, not an unrelated source of intelligence.
    local words = (" " .. t:gsub("[^%w_]", " ") .. " "):gsub("%s+", " ")
    if type(here) == "table" and (words:find(" supplier ", 1, true) or words:find(" suppliers ", 1, true)
        or words:find(" second source ", 1, true)) then
        for _, o in ipairs(here.offers or {}) do
            for _, name in ipairs({ tostring(o.wname or ""), tostring(o.ware or "") }) do
                name = name:lower():gsub("[^%w_]", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
                if name ~= "" and words:find(" " .. name .. " ", 1, true) then return true end
            end
        end
    end
    return false
end

-- CODEX CONVO-GROUND-1: a fresh picture, not another counter or an alteration of the native snapshot.
-- Only a covered statement already delivered to the player may add known other deliveries; held/expired hours say nothing.
local function groundHere(here)
    if type(here) ~= "table" then return here end
    local h = {}; for k, v in pairs(here) do h[k] = v end
    h.offers = {}
    local t = now()
    for _, offer in ipairs(here.offers or {}) do
        local o = {}; for k, v in pairs(offer) do o[k] = v end
        local latest
        for _, c in ipairs(A._supply.list) do
            if c.stn == h.stn and c.fac == h.fac and c.ware == o.ware then
                for _, obs in pairs(c.shareHours or {}) do
                    local at, other = tonumber(obs.at), tonumber(obs.o)
                    if obs.observed == true and obs.delivered == true and at and at <= t and t - at <= 6 * A.SUPPLY.PERIOD_S
                        and other and other >= 0 and other % 1 == 0 and (not latest or at > tonumber(latest.at)) then latest = obs end
                end
            end
        end
        if latest then o.oth = (tonumber(latest.o) > 0) and 1 or 0 end
        h.offers[#h.offers + 1] = o
    end
    return h
end

-- pure: the manager's terms against the engine's offers -> contract fields, or nil + why
function A.SupplyValidate(sup, here)
    if type(sup) ~= "table" then return nil, "no terms" end
    if type(here) ~= "table" or #(here.offers or {}) == 0 then return nil, "this station buys nothing right now" end
    local w = tostring(sup.ware or ""):lower()
    local off
    for _, o in ipairs(here.offers) do
        if o.ware:lower() == w or o.wname:lower() == w then off = o break end
    end
    if not off then return nil, "the station does not buy " .. tostring(sup.ware) end
    local per = math.floor(tonumber(sup.per_hour) or 0)
    if per < 1 then return nil, "no amount named" end
    if per > off.amt then per = off.amt end                     -- never more than the station really wants
    local hours = math.floor(tonumber(sup.hours) or 0)
    if hours < A.SUPPLY.MIN_H then hours = A.SUPPLY.MIN_H end
    if hours > A.SUPPLY.MAX_H then hours = A.SUPPLY.MAX_H end
    local prem = math.floor(tonumber(sup.premium_pct) or 0)
    if prem < 0 then prem = 0 end
    if prem > A.SUPPLY.PREM_MAX then prem = A.SUPPLY.PREM_MAX end
    if A.GroundPremMax then prem = math.min(prem, A.GroundPremMax(groundHere(here), off.ware)) end   -- CODEX CONVO-GROUND-1
    return { ware = off.ware, wname = off.wname, per = per, hours = hours, prem = prem, unit = off.unit, need = off.amt }
end

-- CONSERVATION (the conservation fix review, finding 2): can the buyer's faction pay a premium at all? -> true, or false + "never"
-- (the census has run and never assessed it: it has no treasury to pay from) / "wait" (no census since the load yet). A treasury the
-- census assesses, or a reserve it stored, pays what it can and the rest stands as its debt.
function A.SupplyPayable(fac)
    fac = tostring(fac or "")
    if A.TreasuryPic and A.TreasuryPic(fac) then return true end
    if A.TreasuryHydrate then pcall(A.TreasuryHydrate) end
    local L = A._treasL
    if type(L) == "table" and type(L.fac) == "table" and type(L.fac[fac]) == "table" then return true end
    if type(A._strat) == "table" and next(A._strat) ~= nil then return false, "never" end
    return false, "wait"
end

local function active(c) return c.state == "active" end
local function awaitingAdvance(c) return type(c) == "table" and c.state == "funding" end
local function occupiesSlot(c) return active(c) or awaitingAdvance(c) end

-- SUP-1 only acts when its saved choice has a native Settings row.
local shareSettingsRows, shareSettingsPaired
function A.SupplyShareMode()
    local hub = rawget(_G, "AIC_Hub_Menu")
    local rows = hub and hub.TUNE_ROWS
    if not A._tuneLoaded or not rows then return "off" end
    if rows ~= shareSettingsRows then
        shareSettingsRows, shareSettingsPaired = rows, false
        for _, row in ipairs(rows) do
            if row[1] == "e_supplyShare" and row[2] == "ECONOMIC" and row[3] == "CONTRACTS" then
                shareSettingsPaired = true
                break
            end
        end
    end
    if shareSettingsPaired then return A.SUPPLY.SHARE end
    return "off"
end

-- DEC-199 starts no new advance until the saved choice and Claude's native row are both available.
local advanceSettingRows, advanceSettingPaired
function A.SupplyAdvanceOn()
    local hub = rawget(_G, "AIC_Hub_Menu")
    local rows = hub and hub.TUNE_ROWS
    if not A._tuneLoaded or not rows or A.SUPPLY.ADVANCE ~= true or A.SUPPLY.ON == false then return false end
    if rows ~= advanceSettingRows then
        advanceSettingRows, advanceSettingPaired = rows, false
        for _, row in ipairs(rows) do
            if row[1] == "e_supplyAdvance" and row[2] == "ECONOMIC" and row[3] == "CONTRACTS" and row[4] == "bool" then
                advanceSettingPaired = true
                break
            end
        end
    end
    return advanceSettingPaired
end

-- GEMINI SPEC-BUILD-SUPPLY-1 Slice 1: construction-storage receipts & informed manager recall.
-- Legacy operating records always read mode "prod" and are never inferred as "build".
function A.SupplyRecordMode(rec)
    return (type(rec) == "table" and rec.mode == "build") and "build" or "prod"
end

local buildSettingRows, buildSettingPaired
function A.SupplyBuildOn()
    if A.SUPPLY.BUILD == false then return false end
    if A.TuneGet and A._tuneLoaded ~= true then return nil end
    local hub = rawget(_G, "AIC_Hub_Menu")
    local rows = hub and hub.TUNE_ROWS
    if rows then
        if rows ~= buildSettingRows then
            buildSettingRows, buildSettingPaired = rows, false
            for _, row in ipairs(rows) do
                if (row[1] == "e_buildSupply" and row[2] == "ECONOMIC" and row[3] == "CONTRACTS" and row[4] == "bool")
                    or row.codex == "BSUP1" then
                    buildSettingPaired = true
                    break
                end
            end
        end
        if not buildSettingPaired then return false end
    end
    return true
end

function A.SetSupplyBuildOn(v)
    local nextVal = v ~= false
    if A.SUPPLY.BUILD == nextVal then return end
    A.SUPPLY.BUILD = nextVal
    if A._supplyBoardReady and replayPendingBuildTrades then replayPendingBuildTrades() end
end

-- pure: record one verified paid sale to foreign non-deconstruction buildstorage, deduplicated by (play, branch, seq).
function A.SupplyBuildDeliver(buildList, seqMap, seqOrder, q, at)
    if type(buildList) ~= "table" or type(seqMap) ~= "table" or type(seqOrder) ~= "table" or type(q) ~= "table" then
        return false, "bad args"
    end
    if q.mode ~= "build" or tostring(q.isknown or "1") ~= "1" then return false, "not known build sale" end
    local bs = tostring(q.bs or "")
    local stn = tostring(q.stn or "")
    local fac = tostring(q.fac or "")
    local ware = tostring(q.ware or "")
    local seq = tonumber(q.seq)
    local amt = math.floor(tonumber(q.amt) or 0)
    local unit = math.floor(tonumber(q.unit) or 0)
    local total = math.floor(tonumber(q.total) or 0)
    if bs == "" or stn == "" or bs == stn or fac == "" or fac == "player" or ware == ""
        or not seq or seq < 1 or seq % 1 ~= 0 or amt < 1 or unit < 1 or total < 1 then
        return false, "invalid build trade"
    end
    local rkey = tostring(q.play or "") .. ":" .. tostring(q.branch or "") .. ":" .. tostring(seq)
    if seqMap[rkey] then return false, "duplicate" end
    seqMap[rkey] = true
    seqOrder[#seqOrder + 1] = rkey
    while #seqOrder > (tonumber(A.SUPPLY.BUILD_SEQ_KEEP) or 64) do
        local old = table.remove(seqOrder, 1)
        seqMap[old] = nil
    end
    local t = tonumber(at) or now()
    local mgrseed = tostring(q.mgrseed or "")
    local hit
    for _, r in ipairs(buildList) do
        if r.mode == "build" and r.bs == bs and r.stn == stn and r.fac == fac and r.ware == ware then
            hit = r
            break
        end
    end
    if hit then
        hit.total = hit.total + amt
        hit.value = hit.value + total
        hit.sales = (hit.sales or 1) + 1
        hit.lastAmt, hit.lastUnit, hit.lastAt = amt, unit, t
        if tostring(q.sname or "") ~= "" then hit.sname = tostring(q.sname) end
        if tostring(q.fname or "") ~= "" then hit.fname = tostring(q.fname) end
        if tostring(q.wname or "") ~= "" then hit.wname = tostring(q.wname) end
        if tostring(q.ship or "") ~= "" then hit.lastShip = tostring(q.ship) end
        if mgrseed ~= "" then hit.mgrseed = mgrseed end
    else
        local snameIn, fnameIn, wnameIn = tostring(q.sname or ""), tostring(q.fname or ""), tostring(q.wname or "")
        hit = {
            mode = "build", bs = bs, stn = stn,
            sname = (snameIn ~= "" and snameIn) or "the station",
            fac = fac, fname = (fnameIn ~= "" and fnameIn) or (A.FactionName and A.FactionName(fac)) or "the buyer",
            mgrseed = mgrseed, ware = ware,
            wname = (wnameIn ~= "" and wnameIn) or "construction supplies",
            total = amt, value = total, sales = 1,
            lastAmt = amt, lastUnit = unit,
            firstAt = t, lastAt = t,
            lastShip = tostring(q.ship or ""),
        }
        buildList[#buildList + 1] = hit
        while #buildList > (tonumber(A.SUPPLY.BUILD_KEEP) or 24) do
            table.remove(buildList, 1)
        end
    end
    return true, hit
end

-- pure: contributions known to this specific station manager (same stn, same fac, same seated manager seed).
function A.SupplyBuildContributionsFor(stn, fac, mgrseed, list)
    stn, fac, mgrseed = tostring(stn or ""), tostring(fac or ""), tostring(mgrseed or "")
    if stn == "" or fac == "" or fac == "player" or mgrseed == "" then return {} end
    local out = {}
    for _, r in ipairs(list or (A._supply and A._supply.buildList) or {}) do
        if r.mode == "build" and r.stn == stn and r.fac == fac and tostring(r.mgrseed or "") ~= "" and tostring(r.mgrseed) == mgrseed then
            out[#out + 1] = r
        end
    end
    return out
end

local function supplyWindow(c, k)
    local from = c.t0 + (k - 1) * A.SUPPLY.PERIOD_S
    return from, from + A.SUPPLY.PERIOD_S
end

local function supplierStatement(c, obs)
    return "For hour " .. obs.k .. " of our " .. c.wname .. " agreement at " .. c.sname
        .. ", we received " .. units(obs.p) .. " units from you and " .. units(obs.o) .. " from other suppliers."
end

local function supplierReportKey(c, k)
    return "supplyshare:" .. c.id .. ":" .. k
end

local function stopSupplierWatch(c)
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "supply_share_stop", { ref = c and tostring(c.id), k = c and c.k })
    end
end

local shareMode, sharePollAt, shareRequested
function A.SetSupplyShareMode(mode)
    if mode == A.SUPPLY.SHARE then return end
    if A.SUPPLY.SHARE == "buyer" then stopSupplierWatch() end
    A.SUPPLY.SHARE = mode
    shareMode, sharePollAt, shareRequested = mode, nil, {}
end

local function recordRenewal(c, kind, why)
    c.shareRenewal = c.shareRenewal or {}
    c.shareRenewal[#c.shareRenewal + 1] = { at = now(), kind = kind, why = why }
    if #c.shareRenewal > 6 then table.remove(c.shareRenewal, 1) end
end

function A.SupplyShareReceipt(wire)
    if not A._supplyBoardReady or A.SupplyShareMode() ~= "buyer" then return false end
    wire = tostring(wire or "")
    local fields, manager = wire:match("^(.-)|manager=(.*)$")
    local q = {}
    for key, value in (fields or wire):gmatch("([%w_]+)=([^|]*)") do q[key] = value end
    local k = tonumber(q.k)
    if not k or k < 1 or k % 1 ~= 0 or (q.observed ~= "0" and q.observed ~= "1") then return false end
    local p, o = tonumber(q.p), tonumber(q.o)
    if q.observed == "1" and (not p or not o or p < 0 or o < 0 or p % 1 ~= 0 or o % 1 ~= 0) then return false end
    for _, c in ipairs(A._supply.list) do
        if tostring(c.id) == q.ref and c.stn == q.stn and c.fac == q.fac and c.ware == q.ware
            and type(c.t0) == "number" and type(c.hours) == "number" and type(c.k) == "number"
            and k <= c.hours and k >= math.max(1, c.k - 5)
            and (k <= c.k or (active(c) and k == c.k + 1)) then
            local from, to = supplyWindow(c, k)
            if from ~= tonumber(q.from) or to ~= tonumber(q.to) or to > now() then return false end
            c.shareHours = c.shareHours or {}
            local key = tostring(k)
            if c.shareHours[key] then return false end
            local observed = q.observed == "1"
            c.shareHours[key] = { k = k, at = to, observed = observed, p = observed and p or nil, o = observed and o or nil,
                manager = observed and manager ~= "" and manager or nil }
            for old in pairs(c.shareHours) do
                if tonumber(old) and tonumber(old) < c.k - 5 then c.shareHours[old] = nil end
            end
            save()
            log("SUPPLY #" .. c.id .. " observation hour " .. k .. (observed and " covered" or " incomplete"))
            return true
        end
    end
    return false
end

-- Generate the letter once, then confirm the exact saved payload before
-- submitting it. Native once-receipt replay requires byte-identical wording.
local supplierWork = setmetatable({}, { __mode = "k" })
local function submitSupplierStatement(c, obs, key)
    local work = supplierWork[obs]
    if not work then
        work = {}
        supplierWork[obs] = work
    end
    if not obs.notice then
        if not A.Voice or not A.VoiceFacts then return end
        local realtime = (GetCurRealTime and GetCurRealTime()) or now()
        local plain = { title = "SUPPLY STATEMENT - " .. c.sname, body = supplierStatement(c, obs), sender = c.sname .. " management" }
        local finish = function(_, body, voiced)
            if obs.notice then return end
            local grounded = voiced and type(body) == "string" and body:sub(1, #plain.body) == plain.body
            obs.notice = { title = plain.title, body = grounded and body or plain.body,
                sender = grounded and obs.manager or plain.sender }
            save()
        end
        if not work.voiceUntil then
            work.voiceUntil = realtime + ((A.VOICE_K and A.VOICE_K.wait) or 90) + 5
            A.Voice({ family = "trade", cat = "economy", key = key,
                speaker = { name = obs.manager or plain.sender, role = "manager of " .. c.sname, faction = c.fname },
                facts = A.VoiceFacts(plain.body), must = { plain.body }, plain = plain,
                brief = "Start your message with the exact supplied delivery statement. Keep these totals and do not identify other suppliers.",
                deliver = finish,
            })
        elseif realtime >= work.voiceUntil then
            finish(plain.title, plain.body, false)
        end
    end
    local notice = obs.notice
    if not notice then return end
    if work.verified then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", {
            title = notice.title, sender = notice.sender, body = notice.body, priority = "normal", cmdid = "", ckey = key, once = 1,
        })
    elseif not work.reading and A.LoadCard then
        work.reading = true
        A.LoadCard(TOKEN, function(card, _, reason)
            work.reading = nil
            if reason ~= "ok" then return end
            for _, saved in ipairs(card and card.list or {}) do
                if saved.id == c.id and saved.stn == c.stn and saved.fac == c.fac and saved.ware == c.ware then
                    local hour = saved.shareHours and saved.shareHours[tostring(obs.k)]
                    local recorded = hour and hour.notice
                    work.verified = recorded and recorded.title == notice.title and recorded.body == notice.body and recorded.sender == notice.sender
                    break
                end
            end
            if not work.verified then save() end
        end)
    end
end

-- Retry a closed native receipt after load without re-counting a delivery.
-- Arm the next window before its boundary so a whole hour can be witnessed.
function A.SupplySharePoll()
    if not AddUITriggeredEvent or not A._tuneLoaded then return end
    local mode, t = A.SupplyShareMode(), now()
    if shareMode ~= mode then
        shareMode, sharePollAt, shareRequested = mode, nil, {}
        if mode ~= "buyer" then stopSupplierWatch() end
    end
    if sharePollAt and t + 15 < sharePollAt then sharePollAt, shareRequested = nil, {} end
    if mode ~= "buyer" or not A._supplyBoardReady or t <= 0 or (sharePollAt and t < sharePollAt) then return end
    sharePollAt = t + 15
    local requested = {}
    for _, c in ipairs(A._supply.list) do
        local hour = active(c) and math.min(c.k + 2, c.hours) or c.k
        for k = math.max(1, c.k - 5), hour do
            local obs = c.shareHours and c.shareHours[tostring(k)]
            local key = supplierReportKey(c, k)
            if not obs then
                local from, to = supplyWindow(c, k)
                local previous = shareRequested[key]
                if to + 7 * A.SUPPLY.PERIOD_S >= t then
                    if not previous or (to <= t and previous < to) then
                        local ok = pcall(AddUITriggeredEvent, "ai_influence", "supply_share_watch", {
                            ref = tostring(c.id), k = k, stn = c.stn, fac = c.fac, ware = c.ware, from = from, to = to,
                        })
                        if ok then requested[key] = t end
                    else
                        requested[key] = previous
                    end
                end
            elseif obs.observed and not obs.delivered and k <= c.k then
                submitSupplierStatement(c, obs, key)
            end
        end
    end
    shareRequested = requested
end

function A.SupplyShareDelivered(wire)
    local ref, k = tostring(wire or ""):match("^key=supplyshare:(%d+):(%d+)$")
    if not ref then return end
    for _, c in ipairs(A._supply.list) do
        if tostring(c.id) == ref then
            local obs = c.shareHours and c.shareHours[k]
            if obs and obs.k <= c.k and obs.observed and obs.notice and not obs.delivered then
                obs.delivered = now()
                save()
                log("SUPPLY #" .. ref .. " buyer statement delivered for hour " .. k)
            end
            return
        end
    end
end

-- SUP-1 read model for POWER. Only admitted statements can expose buyer
-- totals. Old quota history is not a supplier observation.
function A.SupplyBoardRows()
    local mode = A.SupplyShareMode()
    local result = { available = A._supplyBoardReady == true, reportsAvailable = mode ~= "off", contracts = {}, short = {} }
    if not result.available then return result end
    local t = now()
    for _, c in ipairs(A._supply.list) do
        if type(c) == "table" and c.id and c.stn and c.ware and (active(c) or c.ended) then
            local running = active(c)
            local row = {
                id = c.id, wareId = c.ware, station = c.sname, stationId = c.stn,
                -- CLAUDE AGENT-WAYS 854 (Forge 0.0.96 lua.raw_engine_id_in_player_text): the ware's game name, never its raw id
                ware = (tostring(c.wname or "") ~= "" and c.wname) or (GetWareData and GetWareData(c.ware, "name")) or "a ware",
                realm = (A.FacDisplay and A.FacDisplay(c.fname, c.fac, "A realm")) or c.fname, realmId = c.fac,   -- CLAUDE AGENT-WAYS 414 (playertextgate R1a): never the raw id
                state = running and "active" or (c.state == "broken" and "broken" or "ended"), ended = c.ended,
                met = c.met, k = c.k, short = c.short, quota = c.per, premiumPct = c.prem,
                delivered = c.total, paid = c.paid, owed = c.owed,
                hours = {}, share = { known = false, why = "Six fully covered buyer statements are required." }, renewal = {},
            }
            if running and t > 0 and type(c.t0) == "number" and type(c.hours) == "number" then
                row.termLeft = math.max(0, c.t0 + c.hours * A.SUPPLY.PERIOD_S - t)
            end
            local history = type(c.hist) == "table" and c.hist or {}
            local p, o, covered = 0, 0, 0
            for i = math.max(1, #history - 5), #history do
                local h = history[i]
                local obs = c.shareHours and c.shareHours[tostring(h.k)]
                local hour = { k = h.k, observed = false }
                if mode == "buyer" and obs and obs.observed and obs.delivered then
                    hour.observed, hour.n, hour.p, hour.o = true, h.target, obs.p, obs.o
                    row.statement = { text = supplierStatement(c, obs), at = obs.delivered }
                    p, o, covered = p + obs.p, o + obs.o, covered + 1
                elseif mode == "sensor" and type(h.cur) == "number" then
                    hour.ownKnown, hour.p = true, h.cur
                end
                row.hours[#row.hours + 1] = hour
            end
            if covered == 6 then
                if p + o > 0 then row.share = { known = true, pct = 100 * p / (p + o) }
                else row.share.why = "No deliveries arrived in the covered hours." end
            end
            for _, entry in ipairs(c.shareRenewal or {}) do
                row.renewal[#row.renewal + 1] = { at = entry.at, kind = entry.kind, why = entry.why }
            end
            result.contracts[#result.contracts + 1] = row
        end
    end
    return result
end

function A.SupplyActive(list)
    local out = {}
    for _, c in ipairs(list or A._supply.list) do if active(c) then out[#out + 1] = c end end
    return out
end
local function find(stn, ware)
    for _, c in ipairs(A._supply.list) do if active(c) and c.stn == stn and c.ware == ware then return c end end
end

-- Station ownership can change. Only a confirmed party can release a signed agreement.
local function releaseEligible(contract, buyer)
    return type(buyer.fac) == "string" and buyer.fac ~= "" and contract.fac == buyer.fac
        and contract.stn == buyer.stn and active(contract)
end

local function stationContracts(h)
    local list, releasable = {}, false
    for _, c in ipairs(A._supply.list) do
        if c.stn == h.stn and (c.fac == nil or c.fac == h.fac) then
            list[#list + 1] = c
            releasable = releasable or releaseEligible(c, h)
        end
    end
    return list, releasable
end

-- pure on a list: sign (or extend) -> the contract, "signed"|"extended", or nil + why
function A.SupplySign(list, here, terms, t, id, advance)
    local n = 0
    for _, c in ipairs(list) do
        if occupiesSlot(c) then
            n = n + 1
            if c.stn == here.stn and c.ware == terms.ware then
                if awaitingAdvance(c) then return nil, "this buyer and ware already have a deal awaiting an advance" end
                if c.fac ~= here.fac then return nil, "the existing agreement was signed with a different buyer" end
                if advance then return nil, "an advance needs a new supply agreement" end
                if c.advance then return nil, "the agreement with the advance keeps its original terms" end
                c.hours = math.min(c.k + A.SUPPLY.MAX_H, c.hours + terms.hours)
                c.per, c.prem, c.need = terms.per, terms.prem, terms.need or c.need
                return c, "extended"
            end
        end
    end
    if n >= A.SUPPLY.ACTIVE_MAX then return nil, "you already hold " .. n .. " standing contracts" end
    local c = { id = id, fac = here.fac, fname = here.fname, stn = here.stn, sname = here.sname, ware = terms.ware,
                wname = terms.wname, per = terms.per, hours = terms.hours, prem = terms.prem, unit = terms.unit, t0 = t,
                k = 0, cur = 0, total = 0, value = 0, met = 0, short = 0, shorts = 0, paid = 0, owed = 0, state = "active", hist = {},
                need = terms.need, needK = 0, idle = 0, idles = 0, idleGot = 0 }
    if advance then
        c.state, c.advance = "funding", advance
    end
    list[#list + 1] = c
    while #list > A.SUPPLY.KEEP do
        local drop
        for i, x in ipairs(list) do if not occupiesSlot(x) then drop = i break end end
        if not drop then break end
        table.remove(list, drop)
    end
    return c, "signed"
end

-- pure: a real sale counts only for the same buyer faction, station and ware.
function A.SupplyDeliver(list, stn, fac, ware, amt, unit, completedAt)
    if type(fac) ~= "string" or fac == "" then return 0 end
    amt = math.floor(tonumber(amt) or 0)
    if amt <= 0 then return 0 end
    local hit = 0
    for _, c in ipairs(list) do
        if active(c) and c.stn == stn and c.fac == fac and c.ware == ware
            and (not completedAt or completedAt >= c.t0 + c.k * A.SUPPLY.PERIOD_S) then
            c.cur, c.total = c.cur + amt, c.total + amt
            c.value = c.value + amt * (tonumber(unit) or c.unit or 0)
            hit = hit + 1
        end
    end
    return hit
end

-- pure: close every hour that has ended -> a list of { c, k, met, cur, due } (and the contracts' new states)
-- relp(fac) -> the faction's standing with the player (nil = unknown); war ends a contract
function A.SupplyClose(list, t, relp)
    local closed = {}
    for _, c in ipairs(list) do
        local guard = 0
        while active(c) and t >= c.t0 + (c.k + 1) * A.SUPPLY.PERIOD_S and guard < 24 do
            guard = guard + 1
            local r = relp and relp(c.fac)
            if r and r <= ((A.REL and A.REL.WAR) or -0.1) then
                c.state, c.ended = "war", "ended by war"
                closed[#closed + 1] = { c = c, k = c.k + 1, war = true }
                break
            end
            if c.gone then
                c.state, c.ended = "gone", "ended - the station is gone"
                closed[#closed + 1] = { c = c, k = c.k + 1, gone = true }
                break
            end
            -- #789 the hour's quota is what the contract asked, never more than the station still wanted when the hour began
            local target = (c.need ~= nil) and math.min(c.per, math.max(0, c.need)) or c.per
            local met, idle, due = false, false, 0
            if target <= 0 then
                -- No buy demand is nobody's failure; its cause is not identified by the offer.
                idle = true
                c.idle, c.idles, c.idleGot = (c.idle or 0) + 1, (c.idles or 0) + 1, (c.idleGot or 0) + c.cur
            else
                c.idles, c.idleGot = 0, 0
                met = c.cur >= target
                if met then
                    c.met, c.shorts = c.met + 1, 0
                    due = math.floor(math.min(c.cur, target) * (c.unit or 0) * c.prem / 100)
                else
                    c.short, c.shorts = c.short + 1, c.shorts + 1
                end
            end
            c.hist[#c.hist + 1] = { k = c.k + 1, cur = c.cur, met = met, idle = idle, target = target }
            while #c.hist > 12 do table.remove(c.hist, 1) end
            closed[#closed + 1] = { c = c, k = c.k + 1, met = met, idle = idle, cur = c.cur, due = due, target = target }
            c.k, c.cur = c.k + 1, 0
            if c.shorts >= A.SUPPLY.SHORTS then c.state, c.ended = "broken", "broken - " .. c.shorts .. " hours short in a row"
            elseif (c.idles or 0) >= A.SUPPLY.IDLE and (c.idleGot or 0) == 0 then c.state, c.ended = "lapsed", "no longer needed"
            elseif c.k >= c.hours then c.state, c.ended = "done", "completed" end
            -- CODEX SPEC4X2b: each output records its own transition, not the shared record's later final state.
            closed[#closed].state = c.state
            if not active(c) then closed[#closed].terminal = c.state end
        end
    end
    return closed
end

-- The existing faction service brief feeds its own people and councils.
function A.SupplyLineFor(fac, list)
    local parts = {}
    for _, c in ipairs(list or A._supply.list) do
        if c.fac == fac then
            parts[#parts + 1] = c.wname .. " to " .. c.sname .. ": " .. c.met .. " of " .. c.k .. " hours met" .. ((c.short > 0) and (", " .. c.short .. " short") or "")
                .. ", " .. units(c.total) .. " units delivered" .. ((c.paid > 0) and (", premium paid " .. credits(c.paid)) or "")
                .. ((c.owed > 0) and (", premium your side still owes " .. credits(c.owed)) or "")
                .. (((c.idle or 0) > 0) and (", " .. c.idle .. " hour(s) when the station needed none") or "")
                .. ((active(c) and c.need ~= nil and c.need < c.per) and (", the station now wants only " .. units(math.max(0, c.need)) .. " an hour") or "")
                .. (active(c) and (" (running, " .. (c.hours - c.k) .. " hours left)") or (" (" .. tostring(c.ended) .. ")"))
        end
    end
    local outstanding = A.SupplyAdvanceBalanceFor and A.SupplyAdvanceBalanceFor(fac)
    if outstanding and outstanding > 0 then
        parts[#parts + 1] = "the commander owes your faction " .. credits(outstanding)
            .. " from overdue supply advances. No further advance while this balance is unpaid"
    end
    if #parts == 0 then return "" end
    return " SUPPLY CONTRACTS WITH THE PLAYER (the engine's record of real deliveries): " .. table.concat(parts, "; ") .. "."
end

-- Capture the native buyer before card reads or a provider completion can yield.
function A.SupplyBindTurn(ctx, token, text)
    A._groundNow = nil   -- CODEX CONVO-GROUND-1: clear before asynchronous card/provider work.
    local here = A._supplyHere
    ctx._supplyTurn, ctx._supplyReleaseTurn = false, nil
    if ctx.courier then return nil end
    local offer = releaseOffer
    releaseTurn, releaseOffer = nil, nil
    if here and ctx.role == "manager" and here.fac == tostring(ctx.real_facid or "")
        and here.seed ~= "" and here.seed == tostring(ctx.seed or ctx.npc_seed or "") then
        ctx._supplyTurn = here
        releaseTurn = { here = here, token = token, text = text }
        if offer and offer.here == here and offer.token == token and releaseEligible(offer.contract, here) then
            releaseTurn.offer = offer.contract
        end
        ctx._supplyReleaseTurn = releaseTurn
    end
    if A.SupplyOfferRemember then A.SupplyOfferRemember(ctx, ctx._supplyTurn) end
    return releaseTurn
end

-- CLAUDE #216 (1133): an AI manager is told what his station makes and sells, read from the engine each turn (read only:
-- never changes a price or a stock). Without it the only price list in his prompt was his buy side, and he invented products.
A._supplyStnIds = A._supplyStnIds or {}
local function stationByCode(idcode, fac)
    idcode, fac = tostring(idcode or ""), tostring(fac or "")
    if idcode == "" or fac == "" or fac == "player" then return nil end
    local okffi, ffi = pcall(require, "ffi")
    if not okffi then return nil end
    local C = ffi.C
    local cached = A._supplyStnIds[idcode]
    if cached then
        local okc, code = pcall(function() return ffi.string(C.GetObjectIDCode(cached)) end)
        if okc and code == idcode then return cached end
        A._supplyStnIds[idcode] = nil
    end
    local ok, hit = pcall(function()
        local n = C.GetNumAllFactionStations(fac)
        if n == 0 then return nil end
        local buf = ffi.new("UniverseID[?]", n)
        n = C.GetAllFactionStations(buf, n, fac)
        for i = 0, n - 1 do
            local sid = ConvertStringTo64Bit(tostring(buf[i]))
            if ffi.string(C.GetObjectIDCode(sid)) == idcode then return sid end
        end
    end)
    if ok and hit then A._supplyStnIds[idcode] = hit; return hit end
    return nil
end
-- CLAUDE #216 (1137) pure: does the player's line ask what the station sells or what a ware costs? Live 1134: asked "What does
-- your station make and sell?", the IYQ-109 manager (sell offers in the system prompt) added "drone components and other
-- electronic parts" to the microchips it makes - a list in a long prompt loses to habit; on the player's line it is read.
A.SUPPLY_SELL_ASK = { "what do you sell", "what does your station sell", "what do you make", "what does your station make",
    "what do you produce", "what does your station produce", "make and sell", "for sale", "what wares", "what can you sell",
    "what can i buy", "sell me", "buy from you", "what would you charge", "how much for", "how much do you charge",
    "how much is", "how much are", "your price", "your prices", "price of", "what do you charge" }
function A.SupplySellAsked(text)
    local s = " " .. tostring(text or ""):lower() .. " "
    for _, p in ipairs(A.SUPPLY_SELL_ASK) do if s:find(p, 1, true) then return true end end
    return false
end
-- the note for the player's line, or nil: the sell offers read this turn, when he asks
function A.SupplySellNote(ctx, text)
    local sl = A._supplySellNow
    if type(sl) ~= "string" or sl == "" or not A.SupplySellAsked(text) then return nil end
    if type(ctx) ~= "table" or tostring(ctx.role or "") ~= "manager" then return nil end
    log("the station's sell offers ride on the player's line")
    return "\n\n[" .. sl:gsub("^%s+", "") .. "]"
end

function A.SupplySellLine(h)
    if type(h) ~= "table" then return "" end
    local id = stationByCode(h.stn, h.fac)
    if not id then return "" end
    local ok, line = pcall(function()
        local products, tradewares, cargo = GetComponentData(id, "products", "tradewares", "cargo")
        cargo = (type(cargo) == "table") and cargo or {}
        local L, seen = {}, {}
        local function add(w, verb)
            if #L >= 6 or type(w) ~= "string" or w == "" or seen[w] then return end
            seen[w] = true
            -- live 1133: GetContainerWareIsSellable is the player's own trade rule - false for an AI factory's products
            -- (IYQ-109: 10,689 microchips at 805 Cr, sellable=false). An AI station sells what it prices; 0 = not offered.
            local price = tonumber(GetContainerWarePrice(id, w, false)) or 0
            if price <= 0 then return end
            local okn, nm = pcall(GetWareData, w, "name")
            L[#L + 1] = ((okn and type(nm) == "string" and nm ~= "") and nm or w) .. " (" .. verb .. "): "
                .. units(cargo[w] or 0) .. " in stock at " .. credits(price) .. " each"
        end
        for _, w in ipairs(products or {}) do add(w, "made here") end
        for _, w in ipairs(tradewares or {}) do add(w, "traded") end
        if #L == 0 then return "" end
        return " WHAT YOUR STATION SELLS (" .. tostring(h.sname) .. ", its own sell offers, read now): " .. table.concat(L, "; ")
            .. ". You sell only these wares, at these prices; your station makes nothing else. Stock held for a buyer is not a sale"
            .. " until the trade is made."
    end)
    if ok and type(line) == "string" then
        if line ~= "" then log("the station's sell offers are in the prompt: " .. tostring(h.sname)) end
        return line
    end
    return ""
end

-- the manager's prompt: the station's real needs and the decision
function A.SupplyPromptBlock(ctx, said)
    A._groundNow = nil   -- CODEX CONVO-GROUND-1: clear before every early return, never inherit another correspondent's ground.
    A._supplySellNow = nil   -- CLAUDE #216 (1137): this turn's sell offers, for the note on the player's line (aic_replygate PriceUserNote)
    if A.SupplyOfferRemember then A.SupplyOfferRemember(ctx, type(ctx)=="table" and ctx._supplyTurn, said) end
    if type(ctx) ~= "table" or tostring(ctx.role or "") ~= "manager" then return "" end
    local h = ctx._supplyTurn
    if h == nil then h = A._supplyHere end
    if ctx.courier then h = ctx.supplyHere end   -- #821b a letter is answered from HIS station's needs, never the one at hand
    if type(h) ~= "table" or h.fac ~= tostring(ctx.real_facid or "") then
        log("no station needs in the prompt: " .. ((type(h) ~= "table") and "no station at hand" or ("station is " .. h.fac .. ", speaker is " .. tostring(ctx.real_facid))))
        return ""
    end
    if not A._supplyHydrated then A.SupplyHydrate() end
    local mine, releasable = stationContracts(h)
    local asked = A.SupplyAsked(said, h)
    if asked then A.SupplyRefreshRel(h.fac) end
    A._supplyMeritNow = A.SupplyMerit(said, ctx, h, A._supply.list, A.SupplyRelOf(h.fac), A.ReachKeptAt and A.ReachKeptAt(h.stn))
    -- CODEX CONVO-GROUND-1: courier needs belong to its recipient; live needs must match this manager's native seed.
    local bound = ctx.courier and h == ctx.supplyHere or (h.seed ~= nil and h.seed ~= "" and h.seed == tostring(ctx.seed or ctx.npc_seed or ""))
    local ground = groundHere(h)
    if bound and A._supplyMeritNow and A.GroundTurn and not (A.LoanAsked and A.LoanAsked(said)) then
        A._groundNow = A.GroundTurn(ground, said, nil)   -- stock-only fallback; the combined merit is not a need score
    end
    -- CLAUDE (Codex paused) 606 BL-PORT-1: the manager knows their own request to the commander and what came of it (aic_reachout.lua;
    -- "" when this station never wrote) - on any line, not only a supply pitch
    local reachLine = (A.ReachRecordFor and A.ReachRecordFor(h.stn)) or ""
    if bound then   -- CLAUDE #216 (1133): rides with the record on every path
        local sl = A.SupplySellLine(h)
        reachLine = reachLine .. sl
        if sl ~= "" then A._supplySellNow = sl end   -- 1137: and on the player's line when he asks what it sells
    end
    -- GEMINI SPEC-BUILD-SUPPLY-1 Slice 1: informed manager recalls verified buildstorage sales without claiming project completion.
    local buildOn = A.SupplyBuildOn() == true
    local speakerSeed = tostring(ctx.seed or ctx.npc_seed or "")
    local myBuild = (bound and buildOn) and A.SupplyBuildContributionsFor(h.stn, h.fac, speakerSeed) or {}
    local hasBsOffers = buildOn and type(h.bsoffers) == "table" and #h.bsoffers > 0
    local buildAsked = buildOn and (hasBsOffers or #myBuild > 0 or h.bsactive) and A.SupplyBuildAsked(said, h)
    local buildRecallLine = ""
    if #myBuild > 0 then
        local bp = {}
        for _, r in ipairs(myBuild) do
            bp[#bp + 1] = r.wname .. " (" .. r.ware .. "): " .. units(r.total) .. " units across " .. r.sales
                .. " paid sale(s) (" .. credits(r.value) .. ") to build storage " .. r.bs
        end
        local bstate = hasBsOffers and "construction storage is still advertising buy offers"
            or (h.bsactive and "construction tasks remain in progress or queued"
            or "no active construction buy offers are currently open (whether a module finished or another supplier filled the rest is unconfirmed)")
        buildRecallLine = " VERIFIED CONSTRUCTION DELIVERIES BY THIS PLAYER TO YOUR STATION'S BUILD STORAGE (" .. tostring(h.sname) .. "): "
            .. table.concat(bp, "; ") .. ". Project state: " .. bstate
            .. ". HONESTY BOUNDARY: confirm only that these materials were delivered and paid for toward construction storage;"
            .. " do NOT claim the commander built or completed a module or the whole project on their own."
    end
    local buildOffersLine = ""
    if hasBsOffers and (asked or buildAsked) then
        local bL = {}
        for i, bo in ipairs(h.bsoffers) do
            if i > 8 then break end
            bL[#bL + 1] = bo.wname .. " (" .. bo.ware .. "): wants " .. units(bo.amt) .. " at " .. credits(bo.unit)
        end
        buildOffersLine = " YOUR STATION'S ACTIVE CONSTRUCTION STORAGE BUY OFFERS (build storage "
            .. tostring(h.bsid ~= "" and h.bsid or "attached")
            .. ", separate from operating station contracts; paid by the engine at delivery, with no hourly premium or advance): "
            .. table.concat(bL, "; ")
            .. ". Do NOT include \"supply\" JSON for construction storage wares unless that ware is also listed in YOUR STATION'S REAL NEEDS above;"
            .. " discuss or invite direct cargo sales to build storage instead."
    end
    -- SUPPLY-709: a valid open negotiation keeps its decision schema on figure-free follow-ups.
    local discussing = bound and ctx._supplyOffer and ctx._supplyOffer == heldOffer and heldOffer.negotiating
    if discussing and not asked then A.SupplyRefreshRel(h.fac) end
    if not asked and not buildAsked and #mine == 0 and not discussing then return reachLine .. buildRecallLine end
    local L = {}
    for i, o in ipairs(h.offers) do
        if i > A.SUPPLY.OFFERS then break end
        L[#L + 1] = o.wname .. " (" .. o.ware .. "): wants " .. units(o.amt) .. " at " .. credits(o.unit)
            .. (o.lvl and (", stock " .. ((o.lvl >= 70) and "badly short" or ((o.lvl >= 40) and "short" or ((o.lvl >= 15) and "adequate" or "well supplied")))) or "")
    end
    local s = " YOUR STATION'S REAL NEEDS (" .. tostring(h.sname) .. ", from its own buy offers): "
        .. ((#L > 0) and table.concat(L, "; ") or "nothing - it is buying nothing right now") .. "."
    if A._supplyBoardReady then
        local current = {}
        for _, c in ipairs(mine) do
            if active(c) then
                current[#current + 1] = c.wname .. " (" .. c.ware .. "): " .. units(c.per)
                    .. " per hour, " .. math.max(0, c.hours - c.k) .. " hours left, " .. (tonumber(c.prem) or 0) .. "% premium"
            end
        end
        s = s .. " ACTUAL ACTIVE SUPPLY CONTRACTS WITH THIS PLAYER AT THIS STATION: "
            .. (#current == 0 and "none" or table.concat(current, "; ")) .. "."
    else
        s = s .. " ACTUAL ACTIVE SUPPLY CONTRACTS WITH THIS PLAYER AT THIS STATION: records unavailable; do not assume any are active."
    end
    s = s .. " The station records supersede earlier dialogue and episode summaries."
        .. " A proposal, a promise or a turn marked no contract was signed is not a standing agreement." .. reachLine .. buildRecallLine .. buildOffersLine
    if A.SUPPLY.ON == false then
        s = s .. " NO NEW SUPPLY CONTRACTS ARE BEING SIGNED: decline new agreements and extensions, and leave supply out."
            .. " Existing agreements remain in force; you may discuss their actual terms."
            .. " Do not promise to enter or record a new agreement."
    end
    if #mine > 0 then
        local r = {}
        local statements = {}
        local buyerMode = A.SupplyAsked(said, h) and A.SupplyShareMode() == "buyer"
        for _, c in ipairs(mine) do
            r[#r + 1] = c.wname .. ": " .. c.met .. " of " .. c.k .. " hours met" .. ((c.short > 0) and (", " .. c.short .. " short") or "")
                .. (((tonumber(c.idle) or 0) > 0) and (", " .. math.floor(tonumber(c.idle)) .. " hour(s) when the station needed none") or "")
                .. (active(c) and (", " .. units(c.cur) .. " of " .. units(c.per) .. " delivered this hour, " .. (c.hours - c.k) .. " hours left") or (" - " .. tostring(c.ended)))
            if buyerMode and c.fac == h.fac and active(c) and c.shareHours then
                for k = c.k, math.max(1, c.k - 5), -1 do
                    local obs = c.shareHours[tostring(k)]
                    if obs and obs.observed and obs.delivered and now() - obs.at <= 6 * A.SUPPLY.PERIOD_S then
                        statements[#statements + 1] = supplierStatement(c, obs)
                        break
                    end
                end
            end
        end
        s = s .. " CONTRACTS WITH THIS PLAYER AT YOUR STATION: " .. table.concat(r, "; ") .. "."
        if #statements > 0 then
            s = s .. " YOUR DELIVERY STATEMENTS ALREADY SENT TO THE COMMANDER: " .. table.concat(statements, " ")
                .. " These are deliveries in those hours. When deciding whether to renew, weigh your current needs,"
                .. " these deliveries and the proposed terms. Keep the ordinary persuasion outcome."
        end
    end
    if releasable then
        -- #794 revocation by agreement (spec: "each agreement has ... expiration and revocation")
        s = s .. " If the commander asks to END a running contract your faction signed, you decide whether to release them without it counting"
            .. " against them. If you agree now, say 'I agree to release you from our contract' and include \"end_contract\":\"<the ware id>\"."
            .. " If you refuse, need to check or ask for conditions, leave that field out; the contract stands."
        local turn = ctx._supplyReleaseTurn
        if turn and turn == releaseTurn and turn.here == h and turn.text == said and turn.offer then
            for _, c in ipairs(mine) do
                if c == turn.offer and releaseEligible(c, h) then
                    s = s .. " You just offered to release the commander from the " .. c.wname
                        .. " contract. If they accept that offer now and you agree, confirm that same release with end_contract set to "
                        .. c.ware .. ". Keep the ordinary check outcome if this turn has one. Any earned payments are still due."
                    break
                end
            end
        end
    end
    if A._groundNow and A.GroundWords then
        local words = A.GroundWords(A._groundNow, A.GROUND and A.GROUND.on)
        if words ~= "" then s = s .. " YOUR POSITION IN THIS SUPPLY NEGOTIATION: " .. words .. ". The existing dice already weigh this situation." end
    end
    if #L > 0 and A.SUPPLY.ON ~= false then   -- SETTINGS: contracts OFF - his running ones show (to release), no new one is offered
        log("the station's needs are in the prompt: " .. #L .. " ware(s) at " .. tostring(h.sname))
        s = s .. " SUPPLY CONTRACT: if the player proposes to keep your station supplied, you decide - from your needs, your faction's"
            .. " interests and what you know of the commander - whether to sign. You may refuse, haggle or ask for proof. Deliveries are bought at"
            .. " your market price when they arrive; the premium is extra that YOUR faction pays the commander for each hour the amount arrives."
            .. " A pitch to take over supplying your station IS an attempt to persuade you (you may already have suppliers):"
            .. " declare the persuade check as usual. The dice already weigh its merit - how short you really are, the commander's standing"
            .. " with your faction and the commander's record of contracts with it - so play the outcome they give."
            .. " If you accept these terms now, say so plainly (for example, 'I accept your terms.') and include \"supply\":{\"agree\":true,\"ware\":\"<a ware id from the list>\",\"per_hour\":<units each hour, at most what"
            .. " you want>,\"hours\":<" .. A.SUPPLY.MIN_H .. "-" .. A.SUPPLY.MAX_H .. ">,\"premium_pct\":<0-" .. A.SUPPLY.PREM_MAX .. ">} in your JSON."
            .. " Sign only a ware with a positive buy offer in the list. If its buy offer is absent, say so and leave supply out."
            .. " agree must be the JSON boolean true only for your present unconditional decision to sign those terms."
            .. " Never use it to override the dice or invent a buy offer. Leave supply out if you are checking facts, still negotiating, or making agreement conditional."
        if bound and A.GroundPremMax and A.GROUND and A.GROUND.on ~= false then
            local caps = {}
            for i, o in ipairs(ground.offers) do
                if i > A.SUPPLY.OFFERS then break end
                caps[#caps + 1] = o.wname .. " at most " .. A.GroundPremMax(ground, o.ware) .. "%"
            end
            s = s .. " EACH WARE'S CURRENT PREMIUM LIMIT (supersedes the general range above): " .. table.concat(caps, "; ") .. "."
        end
        if bound and not ctx.courier and A.SupplyAdvanceOn() then
            local token = ctx._supplyReleaseTurn and ctx._supplyReleaseTurn.token
            local offered = A.SupplyOfferText(ctx, h, token, said)
            local o, scope = A.SupplyAdvanceOffer(offered, h)
            if o then
                local cap, reason = A.SupplyAdvanceLimit(h, {unit=o.unit,
                    per=math.min(o.amt, scope.rate or o.amt),
                    hours=math.min(A.SUPPLY.MAX_H, scope.hours or A.SUPPLY.MAX_H), total=scope.total})
                if scope.advance <= cap then
                    s = s .. " If you accept the exact " .. credits(scope.advance)
                        .. " up-front amount and delivery terms for " .. o.wname .. " now, include advance_cr: " .. scope.advance
                        .. " inside supply. Explain that the advance is credited against deliveries and a short delivery with an unpaid balance can hurt standing."
                        .. " Never say the advance has been paid before confirmation."
                elseif reason then
                    s = s .. " The commander still owes your faction for a previous advance. Decline this advance and leave supply out."
                else
                    s = s .. " The up-front amount exceeds what your faction may approve on these terms. Decline or ask for a lower amount. Leave supply out."
                end
            end
        end
        local payable, pw = A.SupplyPayable(h.fac)   -- the conservation fix review: the fact he decides with
        if not payable and pw == "never" then
            s = s .. " YOUR FACTION KEEPS NO TREASURY TO PAY A PREMIUM FROM: any contract you sign carries premium_pct 0 - or refuse."
        end
    end
    return s
end

-- #787d A SUPPLY PITCH IS A PERSUASION ROLL WITH MERIT (Ken 2026-10-25: "maybe some company already supplies them and now
-- you're trying to take their business ... persuasion isn't the only factor ... there could be modifiers to your dice").
-- The dice stay - they are the backstop that stops anyone talking the model into anything - but a pitch to supply this
-- station is weighed on engine facts, each a bounded modifier on the persuade chance, stated to the manager and logged:
--   NEED     the station's own stock level on that buy offer (how much of its target it still wants); a station someone
--            already keeps stocked gives a pitch little to stand on
--   STANDING his faction's relation with the player (vanilla's bands)
--   RECORD   supply contracts the player kept or broke with this faction
--   ANSWERED (606) requests of THIS station that the player's ships met after its manager wrote (aic_reachout.lua)
-- -> { bonus, parts, ware } or nil when the line is not a supply pitch to this manager. Pure on its inputs.
A.SUPPLY.MERIT = { MIN = -30, MAX = 35 }
local STAND_MERIT = { ally = 10, member = 5, friendly = 0, neutral = 0, unfriendly = -10, enemy = -25 }
local function serviceScore(done, broke)
    return math.min(15, done * 5) - math.min(20, broke * 10)
end

local function requestScore(answered)
    local k = A.REACH_K or {}
    return math.min(tonumber(k.keptMax) or 10, answered * (tonumber(k.keptMerit) or 5))
end

-- Only actual standing and delivery history can back a prepayment. Shortage still helps persuasion.
function A.SupplyAdvanceLimit(here, terms)
    if not A._supplyBoardReady or not A.SupplyPayable(here.fac) then return 0 end
    local outstanding = A.SupplyAdvanceBalanceFor and A.SupplyAdvanceBalanceFor(here.fac)
    if outstanding == nil then return 0 end
    if outstanding > 0 then return 0, "you still owe our faction for a previous advance" end
    local relation = A.SupplyRelOf(here.fac)
    local band = relation ~= nil and A.PowerBand and A.PowerBand(relation)
    local standing = band and STAND_MERIT[band]
    if not standing or standing < 0 then return 0 end
    local kept, broken = 0, 0
    for _, c in ipairs(A._supply.list) do
        if c.fac == here.fac then
            if c.state == "done" and (c.hours or 0) > 0 and (c.met or 0) >= c.hours then kept = kept + 1
            elseif c.state == "broken" then broken = broken + 1 end
        end
    end
    local answered = A.ReachKeptAt and A.ReachKeptAt(here.stn) or 0
    local pct = math.max(0, math.min(A.SUPPLY.MERIT.MAX, standing + serviceScore(kept, broken) + requestScore(answered)))
    local units = math.min(terms.per * terms.hours, terms.total or math.huge)
    local worth = units * terms.unit
    if not (worth > 0 and worth < math.huge) then return 0 end
    return math.min(50000000, math.floor(worth * pct / 100))
end

-- SUP1-STORY-1: single deterministic terminal grade over elapsed, idle, demanded, met and short hours.
function A.SupplyDoneGrade(c)
    if type(c) ~= "table" then return { kind = "broken", k = 0, idle = 0, due = 0, met = 0, short = 0 } end
    local k, idle, met = tonumber(c.k) or 0, tonumber(c.idle) or 0, tonumber(c.met) or 0
    local due = k - idle
    local duePos = math.max(0, due)
    local short = math.max(0, duePos - met)
    if c.state == "broken" or (c.state == "done" and due > 0 and met <= 0) then
        return { kind = "broken", k = k, idle = idle, due = duePos, met = met, short = short }
    end
    if due <= 0 or met >= due then
        return { kind = "kept", k = k, idle = idle, due = duePos, met = met, short = 0 }
    end
    return { kind = "partial", k = k, idle = idle, due = duePos, met = met, short = short }
end

function A.SupplyMerit(said, ctx, here, list, relp, answered)
    if type(ctx) ~= "table" or tostring(ctx.role or "") ~= "manager" then return nil end
    if type(here) ~= "table" or here.fac ~= tostring(ctx.real_facid or "") or #(here.offers or {}) == 0 then return nil end
    if not A.SupplyAsked(said, here) then return nil end
    local t = tostring(said or ""):lower()
    local off
    for _, o in ipairs(here.offers) do if t:find(o.wname:lower(), 1, true) or t:find(o.ware:lower(), 1, true) then off = o break end end
    if not off then for _, o in ipairs(here.offers) do if not off or (o.lvl or 0) > (off.lvl or 0) then off = o end end end
    local bonus, parts = 0, {}
    local words = { against = {}, favour = {} }   -- 608: the same facts in words a manager can say (SupplyRefusalGround)
    if off.lvl then
        local b = (off.lvl >= 70) and 20 or ((off.lvl >= 40) and 10 or ((off.lvl >= 15) and 0 or -10))
        bonus = bonus + b
        parts[#parts + 1] = string.format("need %+d (%s: the station still wants %d%% of its stock)", b, off.wname, off.lvl)
        if b > 0 then words.favour[#words.favour + 1] = "your station is short of " .. off.wname .. " (it still wants " .. off.lvl .. "% of its stock)"
        elseif b < 0 then words.against[#words.against + 1] = "your station is well supplied with " .. off.wname .. " (it wants only " .. off.lvl .. "% of its stock)" end
    end
    local band = A.PowerBand and A.PowerBand(relp)
    if band then
        bonus = bonus + STAND_MERIT[band]
        parts[#parts + 1] = string.format("standing %+d (%s)", STAND_MERIT[band], band)
        if STAND_MERIT[band] > 0 then words.favour[#words.favour + 1] = "your faction counts the commander " .. ((band == "ally") and "an ally" or "one of its own")
        elseif STAND_MERIT[band] < 0 then words.against[#words.against + 1] = "your faction is " .. ((band == "enemy") and "hostile" or "unfriendly") .. " to the commander"
        elseif band == "neutral" then words.against[#words.against + 1] = "your faction is only neutral toward the commander - no particular trust yet" end
    end
    local done, partial, partialPts, broke = 0, 0, 0, 0
    for _, c in ipairs(list or {}) do
        if c.fac == here.fac then
            if c.state == "done" then
                local gr = A.SupplyDoneGrade(c)
                local due, met = gr.due, gr.met
                if gr.kind == "kept" then
                    done = done + 1
                elseif gr.kind == "broken" then
                    broke = broke + 1
                else
                    partial = partial + 1
                    partialPts = partialPts + math.floor(5 * met / due)
                end
            elseif c.state == "broken" then
                broke = broke + 1
            end
        end
    end
    if done + partial + broke > 0 then
        local rec = math.min(15, done * 5 + partialPts) - math.min(20, broke * 10)
        bonus = bonus + rec
        parts[#parts + 1] = (partial > 0)
            and string.format("record %+d (%d contract(s) kept, %d partly kept, %d broken)", rec, done, partial, broke)
            or string.format("record %+d (%d contract(s) kept, %d broken)", rec, done, broke)
        if broke > 0 then words.against[#words.against + 1] = "the commander broke " .. broke .. " supply contract(s) with your faction" end
        if done > 0 then words.favour[#words.favour + 1] = "the commander kept " .. done .. " supply contract(s) with your faction" end
        if partial > 0 then words.favour[#words.favour + 1] = "the commander partly kept " .. partial .. " supply contract(s) with your faction" end
    end
    -- CLAUDE (Codex paused) 606 BL-PORT-1: a request of this station that your ships answered is merit on the roll (the roll stays)
    answered = math.floor(tonumber(answered) or 0)
    if answered > 0 then
        local b = requestScore(answered)
        bonus = bonus + b
        parts[#parts + 1] = string.format("answered %+d (%d request(s) of this station met by your ships)", b, answered)
        words.favour[#words.favour + 1] = "the commander's ships met " .. answered .. " request(s) of your station"
    end
    bonus = math.max(A.SUPPLY.MERIT.MIN, math.min(A.SUPPLY.MERIT.MAX, bonus))
    return { bonus = bonus, parts = parts, ware = off.wname, words = words }
end
-- #83 / SPEC-905 F4: Worldsync runs every 60 s; a conversation start and a supply-contract offer force a fresh relation read
-- for their faction without wiping the rest of _relCache or letting an older 10-min census shadow it.
local function syncSaveScope(sid)
    sid = tostring(sid or A._saveId or "")
    if sid ~= "" and A._worldsyncSaveId ~= sid then
        A._worldsyncSaveId = sid
        A._worldsyncRel = {}
    end
end
function A.SupplyRefreshRel(fac)
    fac = tostring(fac or "")
    if fac == "" or fac == "player" or not AddUITriggeredEvent then return false end
    pcall(function() AddUITriggeredEvent("ai_influence", "worldsync_fac", { fac = fac }) end)
    return true
end
function A.WorldsyncFacIn(param)
    local s = tostring(param or "")
    local fac = s:match("|fac=([^|]*)") or s:match("^fac=([^|]*)") or ""
    local rel = tonumber(s:match("|rel=([^|]*)") or s:match("^rel=([^|]*)"))
    if fac == "" or fac == "player" or not rel or rel ~= rel then return false end
    syncSaveScope(A._saveId)
    A._worldsyncRel = A._worldsyncRel or {}
    A._worldsyncRel[fac] = { r = rel, t = now() }
    local rels = (type(A._relCache) == "table") and A._relCache or {}
    local hit = false
    for _, r in ipairs(rels) do
        if (tostring(r.subject) == "player" and tostring(r.object) == fac)
            or (tostring(r.object) == "player" and tostring(r.subject) == fac) then
            r.relation = rel
            hit = true
        end
    end
    if not hit then rels[#rels + 1] = { subject = "player", object = fac, relation = rel } end
    A._relCache = rels
    return true
end
-- the faction's relation to the player: a fresher forced read (#83 F4), else the council's picture, else the POWER census,
-- else the relation table the comm panel's STANDING row reads (#787e live: an ALLIED manager's standing counted 0 - no council picture of Argon yet)
function A.SupplyRelOf(fac)
    syncSaveScope(A._saveId)
    local w = A._worldsyncRel and A._worldsyncRel[fac]
    local pic = A._strat and A._strat[fac]
    if type(w) == "table" and tonumber(w.r) and (not (type(pic) == "table" and tonumber(pic.t)) or (tonumber(w.t) or 0) >= tonumber(pic.t)) then
        return tonumber(w.r)
    end
    if type(pic) == "table" and tonumber(pic.relp) then return tonumber(pic.relp) end
    local cen = A._power and A._power.cen
    if type(cen) == "table" then for _, r in ipairs(cen.rel or {}) do if r.id == fac then return r.r end end end
    for _, r in ipairs(type(A._relCache) == "table" and A._relCache or {}) do
        if (tostring(r.subject) == "player" and tostring(r.object) == fac) or (tostring(r.object) == "player" and tostring(r.subject) == fac) then
            return tonumber(r.relation)
        end
    end
    return nil
end
-- read once by the dice for THIS line's persuade chance (aic_uix.lua DndTurnCheck), then cleared
function A.SupplyMeritBonus()
    local m = A._supplyMeritNow
    A._supplyMeritNow = nil
    A._supplyMeritRead = (type(m) == "table") and m or nil   -- 608: the merit this line's roll was made of explains a refusal
    if type(m) ~= "table" then return 0 end
    log("PITCH MERIT " .. string.format("%+d", m.bonus) .. " on the persuade chance: " .. table.concat(m.parts, "; "))
    return m.bonus
end

local function sayNow(text)
    local tm = rawget(_G, "X4_Terminal_Menu")
    if tm and tm.active then
        tm.history = tm.history or {}
        table.insert(tm.history, { role = "assistant", err = true, text = text })
        if tm.display then pcall(tm.display) end
    end
end
-- #787e said on the next poll, so it lands UNDER the manager's reply (OnReply runs before the reply is appended)
local function say(text)
    A._supplySay = A._supplySay or {}
    A._supplySay[#A._supplySay + 1] = text
end
-- 621: a record row under the reply, for any system that must tell the player what really happened in this conversation
-- (the poll shows it once the reply is drawn; with no conversation open it is dropped - the caller keeps its own notice)
function A.ChannelRecordLater(text, allow)
    if type(allow) ~= "function" then return say(tostring(text or "")) end
    A._supplySay = A._supplySay or {}
    A._supplySay[#A._supplySay + 1] = { text = tostring(text or ""), allow = allow }
end
function A.SupplySayFlush()
    local q = A._supplySay
    A._supplySay = nil
    for _, t in ipairs(q or {}) do
        if type(t) == "table" then
            local ok, allowed = pcall(t.allow)
            if ok and allowed then sayNow(t.text)
            elseif not ok then log("Channel record scope failed; record withheld: " .. tostring(allowed)) end
        else
            sayNow(t)
        end
    end
end
local function notify(msg)
    pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end)
end

-- CLAUDE (Codex paused) 545 THE CONTRACT'S END (ledger DEC-166, Ken 2026-11-10): an hour closed short, a contract broken and a contract
-- completed are told by the station's manager in their own words (aic_voice.lua), the plain record beneath. Messages set PLAIN, a
-- held or failed call, or a timeout shows the old notice exactly. SETTINGS > OTHER > MESSAGES governs it.
-- pure: what the manager knows about this moment. kind = "short" | "broken" | "done"; x = the hour SupplyClose just closed
function A.SupplyNoticeFacts(c, x, kind)
    local F = { "You manage " .. tostring(c.sname) .. " for " .. tostring(c.fname) .. ".",
        "The commander holds a standing contract to deliver " .. units(c.per) .. " " .. tostring(c.wname) .. " to your station each hour, for "
            .. tostring(c.hours) .. " hours." }
    if kind == "short" or kind == "broken" then
        F[#F + 1] = "Hour " .. tostring(x.k) .. " has just closed short: " .. units(x.cur) .. " of " .. units(x.target or c.per) .. " arrived."
    end
    if kind == "short" then
        F[#F + 1] = "Short hours in a row so far: " .. tostring(c.shorts) .. ". At " .. tostring(A.SUPPLY.SHORTS) .. " in a row the contract is broken."
        F[#F + 1] = "The contract is NOT broken. It still runs: " .. tostring(math.max(0, (tonumber(c.hours) or 0) - (tonumber(c.k) or 0))) .. " more hour(s) to go."
    elseif kind == "broken" then
        F[#F + 1] = "That made " .. tostring(A.SUPPLY.SHORTS) .. " short hours in a row, so the contract is now broken."
        F[#F + 1] = "Over the contract " .. tostring(c.met) .. " of " .. tostring(c.k) .. " hours were met."
    elseif kind == "defaulted" then
        F[#F + 1] = "Your realm failed to pay the agreed reliability premiums across " .. tostring(c.unpaid or A.SUPPLY.UNPAID_MAX) .. " met hours."
        F[#F + 1] = "Future hourly deliveries under this contract are ended, while " .. credits(c.owed) .. " in earned premiums remains owed to the commander."
    else
        local gr = A.SupplyDoneGrade(c)
        F[#F + 1] = "The contract has run its full term and is complete: " .. tostring(gr.met) .. " of " .. tostring(gr.k) .. " hours were met"
            .. (gr.idle > 0 and (" (" .. tostring(gr.idle) .. " needed none).") or ".")
        F[#F + 1] = (gr.kind == "kept")
            and (gr.idle > 0 and "Every needed hour was met. The contract was kept in full." or "Every hour was met. The contract was kept in full.")
            or ((gr.kind == "broken")
                and ("None of its needed hours were met: " .. tostring(gr.short) .. " closed short.")
                or ("It was not broken: it never ran " .. tostring(A.SUPPLY.SHORTS) .. " short hours in a row. But " .. tostring(gr.short)
                    .. " of its hours closed short."))
        if (tonumber(c.owed) or 0) > 0 then F[#F + 1] = "Your realm still owes the commander " .. credits(c.owed) .. " in premiums for met hours." end
    end
    return F
end
local NOTICE_BRIEF = {
    short = "An hour of the commander's supply contract with your station has just closed short, and you are telling them so yourself.",
    broken = "The commander's supply contract with your station has just been broken by missed deliveries, and you are telling them so yourself.",
    defaulted = "Your realm failed to pay the commander's earned supply premiums across three met hours, ending future deliveries while the owed balance remains on the ledger.",
    done = "The commander's supply contract with your station has just run its full term, and you are closing it with them yourself.",
}
local function managerSays(c, x, kind, plainText)
    if not A.Voice then return notify(plainText) end
    local who = (c.mgr and c.mgr ~= "") and tostring(c.mgr) or ("The manager of " .. tostring(c.sname))
    local from = who .. ", " .. tostring(c.sname)
    local ok, sent = pcall(A.Voice, {
        family = "supply",
        speaker = { token = (c.mtk and c.mtk ~= "") and tostring(c.mtk) or nil, name = who, role = "the manager of " .. tostring(c.sname),
            faction = tostring(c.fname or "") },
        facts = A.SupplyNoticeFacts(c, x, kind), brief = NOTICE_BRIEF[kind],
        plain = { title = "SUPPLY - " .. tostring(c.sname), body = plainText, sender = tostring(c.sname) },
        record = (plainText:gsub("^%[Supply%] ", "")), sender = from,
        key = "supply|" .. tostring(c.id) .. "|" .. kind .. "|" .. tostring(x.k),
        deliver = function(title, body, voiced)
            if not voiced then return notify(plainText) end   -- the old notice, exactly
            -- voiced: the words A.Voice checked against the facts, delivered to comms from the manager
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming",
                { title = tostring(title), sender = from, priority = "normal", cmdid = "", body = body }) end)
        end })
    if not ok or not sent then notify(plainText) end
end
-- CLAUDE (Codex paused) 608 (live 607: refused on a failed roll, a manager said "we already have a supply chain in place for
-- microchips" while her station wanted 99% of its stock and she herself had asked the commander for them): a supply pitch that
-- is refused is refused for the facts its roll was made of. Pure. m = what SupplyMerit built -> a sentence for the dice note on the
-- PLAYER'S line (aic_temper.lua DiceUserNote) | "".
-- 609: the wording and the place are replay-proven (probe608b / 608e). On the system prompt's dice line it changed nothing (3 of 3
-- still invented "our logistics are already committed"); on the player's line, told to say the reasons, 4 of 4 named them.
function A.SupplyRefusalGround(m)
    if type(m) ~= "table" or type(m.words) ~= "table" then return "" end
    local against = m.words.against or {}
    if #against == 0 then
        return " THIS IS A SUPPLY PITCH: refuse, and say plainly that you are not persuaded yet. Nothing on record counts against the"
            .. " commander, so give no other reason, and say nothing about how else your station is supplied."
    end
    return " THIS IS A SUPPLY PITCH: refuse, and in the same breath tell the commander why, in your own words. The reasons on record are: "
        .. table.concat(against, "; ") .. ". Give no other reason, and say nothing about how else your station is supplied."
end
-- a kept, partly kept or broken contract with a realm in an open storyline is one beat of that story (aic_storylines.lua; nothing when none is open)
function A.SupplyDoneStory(c, brokenByRun)
    local prefix = "Your contract to supply " .. tostring(c.wname) .. " to " .. tostring(c.sname) .. " was "
    if brokenByRun == false or (type(c) == "table" and c.state == "broken") then
        return prefix .. "broken by missed deliveries", "BROKEN"
    end
    local gr = A.SupplyDoneGrade(c)
    local idleNote = (gr.idle > 0) and (" (" .. tostring(gr.idle) .. " needed none)") or ""
    if gr.kind == "kept" then
        return prefix .. "kept - " .. tostring(gr.met) .. " of " .. tostring(gr.k) .. " hours met" .. idleNote, "KEPT"
    elseif gr.kind == "partial" then
        local detail = tostring(gr.short) .. " short" .. ((gr.idle > 0) and (", " .. tostring(gr.idle) .. " needed none") or "")
        return prefix .. "partly kept - " .. tostring(gr.met) .. " of " .. tostring(gr.k) .. " hours met (" .. detail .. ")", "PARTLY KEPT"
    end
    return prefix .. "broken - 0 of " .. tostring(gr.k) .. " hours met" .. idleNote, "BROKEN"
end
local function storyNote(c, brokenByRun)
    if not A.StoryNoteFor then return end
    local what, out = A.SupplyDoneStory(c, brokenByRun)
    pcall(A.StoryNoteFor, tostring(c.fname or ""), what, out)
end
-- the manager's reply: signed terms -> the contract (validated against the engine's own offers)
-- #794 pure: the manager released a running contract at this station -> the contract, or nil
function A.SupplyRelease(list, buyer, ware, selected)
    if type(buyer) ~= "table" then return nil end
    ware = tostring(ware or ""):lower()
    for _, c in ipairs(list or {}) do
        if releaseEligible(c, buyer) and (not selected or c == selected)
            and (ware == "" or ware == "true" or c.ware:lower() == ware or tostring(c.wname):lower() == ware) then
            c.state, c.ended = "released", "released early by agreement"
            return c
        end
    end
    return nil
end
-- A proposed action in JSON cannot sign while the manager is still deciding in dialogue.
local supplyAccept, supplyHold, releaseAccept, releaseHold, releaseCompleted
local supplyConfirm, supplyDeclared, supplyDelay, supplyAffirmed, supplyWilling, supplyImmediate, supplyRecorded
local function supplyAgrees(reply, release, confirmation, decision)
    if type(reply) ~= "string" or not A.PhraseCompile then return false end
    -- Explicit intent replaces phrase-reading; false or malformed decisions cannot become consent.
    if not release and decision ~= nil and decision ~= true then return false end
    local explicit, statement = not release and decision == true, false
    if not supplyAccept then
        supplyAccept = A.PhraseCompile({
            "(i|we) (will |)(accept|agree to) (the|these|those|your|this) (terms|offer|contract|agreement|deal)",
            "(i|we) (will |hereby |)(sign|renew|extend) (the|this|your|our) (supply |)(contract|agreement)",
            "(i|we) (will |hereby |)(accept|agree to|sign|renew|extend) (a|the|this|your|our) (new |standing |)supply (contract|agreement)",
            "consider (it|the contract|the agreement) signed",
            "(we|you) have a deal",
            "(the|our) (supply |)(contract|agreement) is signed",
        })
        -- A statement of capacity becomes assent when the manager also affirms the standing offer.
        supplyAffirmed = A.PhraseCompile({ "certainly", "yes", "absolutely" })
        supplyWilling = A.PhraseCompile({ "(i|we) can accept (a|the|this|your) (new |standing |)supply of" })
        supplyImmediate = A.PhraseCompile({
            "(the|this|our|your) (standing |)(supply |)(contract|agreement) (will|shall) be (signed|entered into|formalized) (now|immediately)",
        })
        supplyRecorded = A.PhraseCompile({
            -- Legacy 515 new-deal assent; an existing record alone must not renew a contract.
            "(the|this|our|your) (standing |)(supply |)(contract|agreement) (is|is now) (signed|on record)",
            "(the|this|our|your) (standing |)(supply |)(contract|agreement) has been (signed|recorded)",
        })
        supplyConfirm = A.PhraseCompile({
            "(so |)do we have a deal", "(so |)we have a deal on (these|those|the) terms",
        })
        supplyDeclared = A.PhraseCompile({ "(we|you) have a (standing |)supply (contract|agreement)" })
        supplyDelay = A.PhraseCompile({
            "after", "once", "until", "when", "upon", "on receipt of", "tomorrow", "later",
            "(but |)not (today|now|yet)", "next (day|week|month)",
        })
        releaseAccept = A.PhraseCompile({
            "(i|we) (agree to |will |hereby |)(release you from|end|cancel|terminate) (the|this|your|our)",
            "(i|we) (agree to |will |hereby |)(release you|end the contract|cancel the agreement)",
            "(the|our|your) (supply |)(contract|agreement) (is now |is |has been )(released|cancelled|canceled|ended|terminated)",
            "you are released from",
            "(i|we) (have |)(released|cancelled|canceled|ended|terminated) (you from|the|this|your|our)",
            "(i|we) (authorize|have authorized) (the|your) (immediate |early |)release",
        })
        releaseCompleted = A.PhraseCompile({
            "(i|we) (have |)(released|cancelled|canceled|ended|terminated) (you from|the|this|your|our)",
            "(the|our|your) (supply |)(contract|agreement) (is now |is |has been )(released|cancelled|canceled|ended|terminated)",
            "you are released from",
        })
        releaseHold = A.PhraseCompile({
            "(cannot|will not|do not) (release|cancel|end|terminate)",
            "(keep|leave) (the|our|your) (contract|agreement) in (place|force|effect)",
            "(contract|agreement) (stays|remains) in (place|force|effect)",
            "(shall|should|can|could|will) (i|we) (release|cancel|end|terminate)",
            "(after|once|until|when) (i|we|the|our|your)",
        })
        supplyHold = A.PhraseCompile({
            "before (committing|signing|agreeing|accepting)",
            "before (i|we) (commit|sign|agree|accept|renew|extend)",
            "(i|we) (must|need to|have to) (check|review|verify|confirm|consult|think)",
            "let (me|us) (check|review|verify|confirm|consult|think)",
            "(cannot|will not|do not) (agree|accept|sign|commit|renew|extend)",
            "(i|we) (can|could) offer",
            "(shall|should|can|could|will) (i|we) (sign|renew|extend|agree|accept)",
            "subject to", "contingent on", "on condition", "provided that", "only if", "not yet", "no deal",
        })
    end
    local acceptance = release and releaseAccept or supplyAccept
    local confirmed = false
    if confirmation then
        for _, clause in ipairs(A.PhraseSegments(A.PhraseNorm(confirmation))) do
            if A.PhraseStartHit(clause.t, supplyConfirm) then confirmed = true break end
        end
    end
    local agreed, pending, conditional, affirmed = false, false, false, false
    if not release then reply = reply:gsub('%b""', ' '):gsub('“.-”', ' ') end
    for _, clause in ipairs(A.PhraseSegments(A.PhraseNorm(reply))) do
        local words = clause.t
        if explicit and clause.q then return false end
        statement = statement or not clause.q
        if A.PhraseHit(words, supplyHold, false) or (release and A.PhraseHit(words, releaseHold, false)) then return false end
        conditional = conditional or words:find(" if ", 1, true) or words:find(" unless ", 1, true)
            or words:find(" except ", 1, true)
        -- The decision is not a waiver of a spoken condition, delay, question or refusal.
        if explicit and (conditional or A.PhraseHit(words, supplyDelay, false)) then return false end
        local _, acceptEnd = A.PhraseStartHit(words, acceptance)
        local accepts = acceptEnd ~= nil
        if not release and not clause.q then
            -- An unconditional statement that the proposed contract is signed now is consent.
            local _, immediateEnd = A.PhraseStartHit(words, supplyImmediate)
            accepts = accepts or (immediateEnd ~= nil and words:sub(immediateEnd + 1) == " ")
            local _, recordedEnd = A.PhraseStartHit(words, supplyRecorded)
            accepts = accepts or (confirmation ~= nil and recordedEnd ~= nil and words:sub(recordedEnd + 1) == " ")
            local _, assentEnd = A.PhraseStartHit(words, supplyAffirmed)
            local terms = assentEnd and words:sub(assentEnd + 1) or words
            accepts = accepts or ((affirmed or assentEnd ~= nil) and A.PhraseStartHit(terms, supplyWilling) ~= nil)
            affirmed = (assentEnd ~= nil and terms == " ") or (affirmed and words == " commander ")
        else
            affirmed = false
        end
        if acceptEnd and not release and clause.w[2] == "will" and (clause.w[3] == "accept" or clause.w[3] == "agree") then
            local tail = words:sub(acceptEnd + 1)
            if tail ~= " " and tail ~= " now " and tail ~= " on these terms " and tail ~= " on those terms " then return false end
        end
        local declares = false
        if confirmed then
            local _, declaredEnd = A.PhraseStartHit(words, supplyDeclared)
            declares = declaredEnd ~= nil and words:sub(declaredEnd + 1) == " "
        end
        if not release and (A.PhraseStartHit(words, supplyDelay) or ((accepts or declares) and A.PhraseHit(words, supplyDelay, false))) then
            conditional = true
        end
        if conditional and (pending or declares or A.PhraseHit(words, acceptance)) then return false end
        pending = pending or accepts or declares or words == " agreed " or words == " deal "
        if clause.d ~= "," then
            if pending and conditional then return false end
            agreed = agreed or (pending and not clause.q)
            pending, conditional = false, false
        end
    end
    return (explicit and statement) or agreed or (pending and not conditional)
end

-- A held action owns no new promise or memory. Keep honest legacy deferrals in character;
-- contradictory structured assent or a spoken signature instead gets the factual held outcome.
local supplyActiveState
local function spokenSupplyClaim(obj)
    local claim = supplyAgrees(obj.reply, false, "") and true or false
    if not claim and type(obj.reply) == "string" and A.PhraseCompile then
        local words = obj.reply:gsub('%b""', " "):gsub("“.-”", " ")
        if not supplyActiveState then supplyActiveState = A.PhraseCompile({
            "(the|this|our|your) (standing |)(supply |)(contract|agreement) (is|is now) active",
            "(the|this|our|your) (standing |)(supply |)(contract|agreement) has been activated",
        }) end
        for _, clause in ipairs(A.PhraseSegments(A.PhraseNorm(words))) do
            if not clause.q and (supplyAgrees(clause.t, false, "") or A.PhraseStartHit(clause.t, supplyActiveState)) then
                claim = true break
            end
        end
    end
    return claim
end
local function heldSupply(obj, why)
    local claim = obj.supply.agree ~= nil or spokenSupplyClaim(obj)
    return false, (A.ECON_CLAIMS ~= false and claim) and why or nil, true
end

-- The same station record that briefs the manager also checks assertions of an existing contract.
local existingSupplyClaim, supplyImmediateClaim, supplyClaimCount, supplyCountNoun, supplyClaimCondition
local function namedSupplyWare(rows, text)
    for _, row in ipairs(rows) do
        for _, value in ipairs({ row.ware, row.wname }) do
            local name = A.PhraseNorm(value):match("^%s*(.-)%s*$")
            if name ~= "" and text:find(" " .. name .. " ", 1, true) then return row end
        end
    end
end
function A.SupplyExistingCorrection(reply, ctx, said, token)
    if A.ECON_CLAIMS == false or type(reply) ~= "string" or type(ctx) ~= "table" or ctx.courier or ctx.role ~= "manager"
        or not A.PhraseCompile then return nil end
    local h = ctx._supplyTurn
    if type(h) ~= "table" or h ~= A._supplyHere
        or not (A.IsOpenCorrespondent and A.IsOpenCorrespondent(token)) then return nil end
    if not existingSupplyClaim then
        -- Claims are checked separately from assent: a missing supply field cannot hide a spoken signature.
        supplyImmediateClaim = A.PhraseCompile({
            "(the|this|our|your) (standing |)(supply |)(contract|agreement) (will|shall) be (signed|entered into|formalized) (now|immediately)",
        })
        supplyClaimCount = A.PhraseCompile({ "(i|we) (currently |already |)(have|hold)" })
        supplyCountNoun = A.PhraseCompile({ "(active |existing |current |)(standing |)supply (contracts|contract|agreements|agreement)" })
        supplyClaimCondition = A.PhraseCompile({ "if", "unless", "after", "once", "until", "when", "upon", "subject to", "provided that" })
        existingSupplyClaim = A.PhraseCompile({
            "(i|we) already (have|hold) (a|an|the|our|your) (active |existing |current |)(standing supply|standing|supply) (contract|agreement)",
            "(i|we) (have|hold) (a|an|the|our|your) (active|existing|current) (standing supply|standing|supply) (contract|agreement)",
            "(our|the|your) (standing supply|standing|supply) (contract|agreement) (is|remains) (active|in place|in force)",
            "our (logs|records) (show|confirm) an active (standing supply|standing|supply) (contract|agreement)",
        })
    end
    local clauses = A.PhraseSegments(A.PhraseNorm(reply:gsub('%b""', ' '):gsub('“.-”', ' ')))
    local conditional = {}
    for _, clause in ipairs(clauses) do
        if clause.q or A.PhraseHit(clause.t, supplyClaimCondition, false) then
            conditional[clause.s] = true
        end
    end
    local contracts = stationContracts(h)
    local standing = {}
    for _, c in ipairs(contracts) do if active(c) then standing[#standing + 1] = c end end
    local countWords = { zero = 0, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6,
        seven = 7, eight = 8, nine = 9, ten = 10, eleven = 11, twelve = 12 }
    for _, clause in ipairs(clauses) do
        if not conditional[clause.s] then
            if A.SUPPLY.ON == false and A.SupplyAsked(said, h) and A.PhraseStartHit(clause.t, supplyImmediateClaim) then
                log("SUPPLY spoken signature held: new supply contracts are OFF")
                ctx._supplyReplyNote = "[No contract: no new supply contracts are being signed.]"
                return "I have not signed a new supply agreement. No new supply contracts are being signed."
            end
            local _, ending = A.PhraseStartHit(clause.t, supplyClaimCount)
            local word, rest
            if ending then word, rest = clause.t:sub(ending + 1):match("^ (%w+) (.+)$") end
            local number = word and (tonumber(word) or countWords[word])
            local aboutPlayer = clause.t:find(" with you ", 1, true) or clause.t:find(" with the commander ", 1, true)
            if number and aboutPlayer and A.PhraseStartHit(" " .. tostring(rest), supplyCountNoun) then
                if not A._supplyBoardReady then return "I need to check our station records before I can confirm our supply contracts." end
                if number ~= #standing then
                    local wares = {}
                    for _, c in ipairs(standing) do wares[#wares + 1] = tostring(c.wname) end
                    log("SUPPLY existing contract count corrected: " .. h.stn .. " claimed=" .. number .. " actual=" .. #standing)
                    return "I checked our records. We have " .. #standing .. " active supply contract" .. (#standing == 1 and "" or "s")
                        .. " at this station" .. (#wares > 0 and (": " .. table.concat(wares, "; ")) or "") .. "."
                end
            end
        end
        if not conditional[clause.s] and A.PhraseStartHit(clause.t, existingSupplyClaim) then
            local ware = namedSupplyWare(h.offers, clause.t) or namedSupplyWare(contracts, clause.t)
            if not ware then
                local request = A.PhraseNorm(said)
                ware = namedSupplyWare(h.offers, request) or namedSupplyWare(contracts, request)
            end
            if not A._supplyBoardReady then
                return "I need to check our station records before I can confirm a standing supply contract."
            end
            local supported, latest = false, nil
            for _, c in ipairs(contracts) do
                if not ware or c.ware == ware.ware then
                    latest = c
                    if active(c) then supported = true; break end
                end
            end
            if not supported then
                log("SUPPLY existing contract claim corrected: " .. h.stn .. " " .. (ware and ware.ware or "(no ware named)"))
                if ware and latest and latest.state == "broken" then
                    return "I checked our records. Our standing supply contract for " .. ware.wname
                        .. " ended after missed deliveries. A new contract would need a separate agreement."
                end
                return "I checked our records. We have no active standing supply contract with you"
                    .. (ware and (" for " .. ware.wname) or "") .. " at this station."
            end
        end
    end
end

local releaseRequest, releaseDenied, releaseGeneric
local releaseProposed, releaseQuestion
local function shortReleaseReference(subject)
    local _, ending = A.PhraseStartHit(subject, releaseGeneric)
    local tail = ending and subject:sub(ending + 1)
    return tail == " " or tail == " early " or tail == " now "
        or tail == " by agreement " or tail == " by mutual agreement "
end

local function releaseCandidates(list, buyer, subject)
    local named, sole, count = nil, nil, 0
    for _, c in ipairs(list) do
        if active(c) and c.stn == buyer.stn then
            if releaseEligible(c, buyer) then sole, count = c, count + 1 end
            -- Preserve explicit references to another party's agreement so
            -- they cannot fall through to the verified buyer's sole contract.
            local name, ware = A.PhraseNorm(c.wname), A.PhraseNorm(c.ware)
            if (name ~= "  " and subject:find(name, 1, true)) or subject:find(ware, 1, true) then
                if named then return nil, nil, 2, true end
                named = c
            end
        end
    end
    return named, sole, count, false
end

local function releasePhrases()
    if releaseRequest then return end
    releaseRequest = A.PhraseCompile({
        "(will|would|can|could) (you|we) (please |)(release me from|end|cancel|terminate)",
        "(please |)(release me from|end|cancel|terminate)",
        "i (want|need|would like) (you to|to) (end|cancel|terminate|get out of|be released from)",
        "(can|may|could) i be released from", "let us (end|cancel|terminate)",
    })
    releaseGeneric = A.PhraseCompile({ "(the|that|this|my|our|your) (supply |)(contract|agreement)" })
    releaseProposed = A.PhraseCompile({
        "(shall i|shall we|would you like me to) (authorize the immediate release of|release you from|end|cancel)",
    })
    releaseQuestion = A.PhraseCompile({ "if", "unless", "after", "until", "later", "only if" })
    releaseDenied = A.PhraseCompile({
        "(do not|cannot|must not|should not|will not) (release|end|cancel|terminate)",
        "(keep|leave) (the|our|my) (contract|agreement) in (place|force)",
        "if", "unless",
    })
end

-- Nil is ordinary dialogue. False is a concrete offer we could not bind.
local function rememberReleaseOffer(turn, here, token, said, reply)
    if not turn or turn ~= releaseTurn or turn.here ~= here or turn.token ~= token or not A.PhraseCompile then return end
    releasePhrases()
    local source = A.PhraseNorm(tostring(reply or ""):gsub('%b""', ' '):gsub('“.-”', ' '))
    local clauses = A.PhraseSegments(source)
    local last = clauses[#clauses]
    if not last or not last.q or A.PhraseHit(source, releaseQuestion, false) then return end
    local _, ending = A.PhraseStartHit(last.t, releaseProposed)
    if not ending then return end
    local subject = last.t:sub(ending + 1)
    if not (subject:find(" contract ", 1, true) or subject:find(" agreement ", 1, true)) then return end
    local target, sole, count, ambiguous = releaseCandidates(A._supply.list, here, subject)
    if ambiguous then return false end
    if not target and shortReleaseReference(subject) then
        target, _, _, ambiguous = releaseCandidates(A._supply.list, here, source)
        if ambiguous then return false end
        if not target then
            target, _, _, ambiguous = releaseCandidates(A._supply.list, here, A.PhraseNorm(said))
            if ambiguous then return false end
        end
        if not target and count == 1 then target = sole end
    end
    if not target or not releaseEligible(target, here) then return false end
    releaseOffer = { here = here, token = token, contract = target }
    return true
end

local function releaseRequestSubject(text)
    if type(text) ~= "string" or not A.PhraseCompile then return nil end
    releasePhrases()
    local line = A.PhraseNorm(text)
    local bareYes = line:match("^ yes ?[,.!]? $") or line:match("^ yes please ?[,.!]? $")
    if not bareYes and not (line:find(" contract ", 1, true) or line:find(" agreement ", 1, true)) then return nil end
    if A.PhraseHit(line, releaseDenied, false) then return nil end
    local subject
    for _, clause in ipairs(A.PhraseSegments(line)) do
        local _, ending = A.PhraseStartHit(clause.t, releaseRequest)
        if ending then
            if subject then return nil end
            subject = clause.t:sub(ending + 1)
        end
    end
    if not bareYes and (not subject or not (subject:find(" contract ", 1, true) or subject:find(" agreement ", 1, true))) then return nil end
    return subject, bareYes
end

local function requestedRelease(list, buyer, field, text, offered)
    local subject, bareYes = releaseRequestSubject(text)
    if not subject and not bareYes then return nil end
    local target, sole, count, ambiguous = releaseCandidates(list, buyer, subject or "")
    if ambiguous then return nil end
    if offered and not releaseEligible(offered, buyer) then offered = nil end
    if not target and (bareYes or shortReleaseReference(subject)) then
        if offered then
            -- Released, replaced or rehydrated entries cannot be accepted by an old conversation.
            for _, c in ipairs(list) do
                if c == offered then target = c; break end
            end
        elseif not bareYes and count == 1 and not subject:find("^ that ") then
            -- Preserve the existing unambiguous direct request. "That" requires a live referent.
            target = sole
        end
    end
    if not target or not releaseEligible(target, buyer) then return nil end
    local chosen = tostring(field):lower()
    if chosen == target.ware:lower() or chosen == tostring(target.wname):lower() or (chosen == "true" and count == 1) then
        return target
    end
end

-- CODEX SUPPLY-TERMS-1 (DEC193 A): the player's words bound the existing hourly contract; no new deal kind.
local OFFER_SMALL = { zero=0, one=1, two=2, three=3, four=4, five=5, six=6, seven=7, eight=8, nine=9,
    ten=10, eleven=11, twelve=12, thirteen=13, fourteen=14, fifteen=15, sixteen=16, seventeen=17,
    eighteen=18, nineteen=19, twenty=20, thirty=30, forty=40, fifty=50, sixty=60, seventy=70, eighty=80, ninety=90 }
local OFFER_SCALE = { thousand=1000, million=1000000 }
local OFFER_HOUR = { h=true, hr=true, hrs=true, hour=true, hours=true }
local function offerTokens(text)
    local s = tostring(text or ""):lower():gsub("(%d)%s*%%", "%1 percent"):gsub("(%d)cr%f[%A]", "%1 cr")
    s = s:gsub("(%d)%.(%d)", "%1qdot%2"):gsub("/%s*hour[s]?", " per hour "):gsub("/%s*h%f[%A]", " per hour ")
    s = A.PhraseNorm and A.PhraseNorm(s) or (" " .. s .. " ")
    local words = {}; for word in s:gmatch("%S+") do words[#words+1] = word:gsub("qdot", ".") end
    return words
end
local function offerNumber(w, i)
    local raw, suffix = tostring(w[i] or ""):match("^(%d[%d%.]*)([km]?)$")
    if raw then
        local n, j = tonumber(raw), i+1
        if not n then return nil, j end
        n = n * ((suffix == "k" and 1000) or (suffix == "m" and 1000000) or 1)
        if OFFER_SCALE[w[j]] then n=n*OFFER_SCALE[w[j]];j=j+1 end
        return n, j
    end
    if OFFER_SMALL[w[i]] == nil then return nil, i+1 end
    local sum, group, j, prior = 0, 0, i, nil
    while w[j] do
        local v = OFFER_SMALL[w[j]]
        if v ~= nil then
            if prior and prior < 20 and v < 100 then return nil, j+1 end
            group=group+v;prior=v;j=j+1
        elseif w[j] == "hundred" and group > 0 and group < 10 then group=group*100;prior=nil;j=j+1
        elseif OFFER_SCALE[w[j]] then sum=sum+math.max(1,group)*OFFER_SCALE[w[j]];group=0;prior=nil;j=j+1
        elseif w[j] == "and" and (OFFER_SMALL[w[j+1]] ~= nil) then j=j+1
        else break end
    end
    return sum+group, j
end
local function offerWareEnd(words, i, ware, wname)
    for _, name in ipairs({ tostring(wname or ""), tostring(ware or "") }) do
        local form=offerTokens(name);local yes=#form>0
        for n, word in ipairs(form) do
            local got=words[i+n-1]
            if got ~= word and not (n==#form and word:sub(-1)=="s" and got==word:sub(1,-2)) then yes=false;break end
        end
        if yes then return i+#form end
    end
end
function A.SupplyOfferScope(text, ware, wname)
    local w=offerTokens(text);local scope={};local quantities=0
    local raw=tostring(text or "");if raw:match("^%s*%-%s*%d") or raw:match("%s%-%s*%d") then scope.ambiguous=true end
    local function put(key,n)
        if not n or n~=n or n<1 or n>9007199254740991 or n~=math.floor(n) then scope.ambiguous=true;return end
        if scope[key] and scope[key]~=n then scope.ambiguous=true else scope[key]=n end
    end
    local i=1
    while i<=#w do
        local n,j=offerNumber(w,i)
        if n then
            local nextw,prev=w[j],w[i-1]
            if nextw=="percent" or nextw=="premium" then
                -- A reliability premium is not cargo, a price or a duration.
            elseif nextw=="cr" or nextw=="credit" or nextw=="credits" then
                local after, tail = w[j+1], w[j+2]
                if after=="upfront" or (after=="up" and tail=="front") or (after=="in" and tail=="advance") then
                    put("advance",n)
                elseif prev=="at" or after=="each" or after=="per" then
                    put("price",n)
                else
                    scope.ambiguous=true
                end
            elseif OFFER_HOUR[nextw] then
                put("hours",n);scope.additional=scope.additional or prev=="another" or prev=="additional" or prev=="more"
            else
                -- An unlabelled endpoint still makes a range/choice ambiguous; never silently take the labelled endpoint.
                if prev=="between" or prev=="or" or nextw=="or" or nextw=="to" then scope.ambiguous=true end
                local k,generic=j,false
                if w[k]=="unit" or w[k]=="units" then generic=true;k=k+1;if w[k]=="of" then k=k+1 end end
                local finish=offerWareEnd(w,k,ware,wname)
                if finish then k=finish;generic=true end
                local explicitTotal=(w[k]=="in" and (w[k+1]=="total" or w[k+1]=="all")) or w[k]=="altogether"
                local cadence=w[k]=="per" or w[k]=="an" or w[k]=="each" or w[k]=="every"
                local rate=(cadence and OFFER_HOUR[w[k+1]]) or w[k]=="hourly"
                if generic and cadence and not rate then scope.ambiguous=true end
                if generic or explicitTotal or rate then
                    quantities=quantities+1;put(rate and "rate" or "total",n)
                end
            end
            i=j
        else i=i+1 end
    end
    local norm=" "..table.concat(w," ").." "
    if (quantities>1 and norm:find(" or ",1,true)) or norm:find(" might ",1,true) or norm:find(" maybe ",1,true)
        or norm:find(" roughly ",1,true) or norm:find(" about ",1,true) then scope.ambiguous=true end
    if scope.advance then
        for _, word in ipairs({ "no", "not", "never", "without", "unless", "or", "perhaps", "hypothetically" }) do
            if norm:find(" " .. word .. " ",1,true) then scope.ambiguous=true; break end
        end
    end
    return scope
end
local function offerHasFigures(text)
    local words=offerTokens(text)
    for i=1,#words do if offerNumber(words,i)~=nil then return true end end
    return false
end
local offerContinue
local function offerContinues(text)
    if not A.PhraseCompile then return false end
    local norm=A.PhraseNorm(text)
    for _, w in ipairs({" not "," no "," never "," cannot ","n't"," if "," unless "," maybe "," perhaps "}) do
        if norm:find(w,1,true) then return false end
    end
    offerContinue=offerContinue or A.PhraseCompile({
        "(please |)(confirm|sign|use|keep|accept) (these|those|the same|my|that) (terms|offer)",
        "(i|we) (confirm|accept|agree to) (these|those|the same|my|that) (terms|offer)",
        "(my|that) offer (still |)stands",
    })
    for _, clause in ipairs(A.PhraseSegments(norm)) do
        if A.PhraseStartHit(clause.t,offerContinue) or (supplyConfirm and A.PhraseStartHit(clause.t,supplyConfirm)) then return true end
    end
    return false
end
-- SUPPLY-709: an explicit refusal closes a discussion; a deferral or counter-offer does not.
local negotiationRefusal, supplierAdmission
local function supplyRefused(reply)
    if type(reply) ~= "string" or not A.PhraseCompile then return false end
    negotiationRefusal = negotiationRefusal or A.PhraseCompile({
        "(i|we) (will not|cannot|do not|refuse to) (sign|accept|agree to)",
        "(i|we) (reject|decline|withdraw) (the|this|your|my) (offer|terms|contract|agreement)",
        "(forget|cancel) (this|the|our) (deal|offer|discussion)", "no deal",
    })
    local clauses = A.PhraseSegments(A.PhraseNorm(reply:gsub('%b""', ' ')))
    local conditional = {}
    for _, c in ipairs(clauses) do
        if c.q or c.t:find(" if ",1,true) or c.t:find(" unless ",1,true)
            or c.t:find(" until ",1,true) or c.t:find(" after ",1,true)
            or c.t:find(" not yet ",1,true) then conditional[c.s] = true end
    end
    for _, c in ipairs(clauses) do
        if not conditional[c.s] and A.PhraseStartHit(c.t,negotiationRefusal) then return true end
    end
    return false
end

local function supplierAccepted(reply)
    if type(reply) ~= "string" or not A.PhraseCompile then return false end
    supplierAdmission = supplierAdmission or A.PhraseCompile({
        "(you are|you're) (now |)(on|added to) (the|our)",
        "(i|we) (have |)(added|put) you on (the|our)",
    })
    local clauses = A.PhraseSegments(A.PhraseNorm(reply:gsub('%b""', ' ')))
    local conditional = {}
    for _, c in ipairs(clauses) do
        if c.q or c.t:find(" if ",1,true) or c.t:find(" unless ",1,true)
            or c.t:find(" after ",1,true) or c.t:find(" once ",1,true)
            or c.t:find(" upon ",1,true) or c.t:find(" until ",1,true) then conditional[c.s] = true end
    end
    for _, c in ipairs(clauses) do
        if not conditional[c.s] and A.PhraseStartHit(c.t,supplierAdmission)
            and (c.t:match(" supply list $") or c.t:match(" supplier list $")) then return true end
    end
    return false
end

local function holdUnrecordedSupply(obj, ctx, h, token, text)
    if A.ECON_CLAIMS == false or not (A.SupplyAsked(text,h)
        or (ctx._supplyOffer and ctx._supplyOffer == heldOffer and heldOffer.negotiating)) then return nil end
    if not (supplyAgrees(obj.reply,false,"") or supplierAccepted(obj.reply)) then return nil end
    local offered = A.SupplyOfferText(ctx,h,token,text) or text
    local ware = namedSupplyWare(h.offers,A.PhraseNorm(offered))
        or namedSupplyWare(h.offers,A.PhraseNorm(obj.reply))
    -- A status report about a genuinely running agreement is not a new signature.
    for _, c in ipairs(stationContracts(h)) do
        if active(c) and (not ware or c.ware == ware.ware) then return nil end
    end
    local scope = A.SupplyOfferScope(offered,ware and ware.ware or "",ware and ware.wname or "")
    local missing = {}
    if not (scope.total or scope.rate) then missing[#missing+1] = "amount" end
    if not scope.hours then missing[#missing+1] = "duration" end
    local fact = "I have not signed that supply agreement."
    if A.SUPPLY.ON == false then
        fact = fact .. " No new supply contracts are being signed."
    elseif #missing > 0 then
        fact = fact .. " Please state the " .. table.concat(missing," and ") .. " before we sign."
    end
    ctx._supplyReplyNote = "[No supply contract was signed" .. (#missing>0 and (": the "..table.concat(missing," and ")..(#missing==1 and " still needs agreement" or " still need agreement")) or "") .. ".]"
    log("SUPPLY spoken acceptance held: no contract terms were submitted")
    local kept = {}
    for sentence in tostring(obj.reply or ""):gmatch("[^.!?]+[.!?]*") do
        if not (supplyAgrees(sentence,false,"") or supplierAccepted(sentence)) then
            kept[#kept+1] = sentence:match("^%s*(.-)%s*$")
        end
    end
    return fact .. (#kept>0 and (" "..table.concat(kept," ")) or "")
end

-- Capture only the real player's figures on the open native channel, before the model reply; no merging of separate offers.
function A.SupplyOfferRemember(ctx, here, text)
    local token=A.OpenCorrespondentToken and A.OpenCorrespondentToken() or nil
    if heldOffer and (heldOffer.here~=A._supplyHere or heldOffer.token~=token or A.SUPPLY.ON==false) then heldOffer=nil end
    if type(ctx)~="table" then return end
    ctx._supplyOffer=nil
    if ctx.courier or A.SUPPLY.ON==false or type(here)~="table" or here~=A._supplyHere or ctx._supplyTurn~=here
        or not token or here.fac~=tostring(ctx.real_facid or "") then return end
    local ok, peer=pcall(A.ResolveNpcToken,ctx)
    if not ok or tostring(peer)~=token then return end
    heldOffer=heldOffer or {here=here,token=token}
    if text~=nil and supplyRefused(text) then closeSupplyOffer(ctx); heldOffer=nil; return end
    if text~=nil and A.SupplyAsked(text,here) then heldOffer.negotiating=true end
    if text~=nil and offerHasFigures(text) then
        -- A numeric turn is a new WHOLE offer. Invalid/incomplete terms cannot later revive the older figures or price.
        heldOffer={here=here,token=token,negotiating=heldOffer.negotiating}
        for _,o in ipairs(here.offers or {}) do
            local scope=A.SupplyOfferScope(text,o.ware,o.wname)
            if not scope.ambiguous and (scope.total or scope.rate) then heldOffer.text=tostring(text);break end
        end
    end
    ctx._supplyOffer=heldOffer
end
-- The reply may reuse a known offer only on an explicit figure-free continuation of THIS unchanged live turn.
function A.SupplyOfferText(ctx, here, token, text)
    local snapshot=type(ctx)=="table" and ctx._supplyOffer
    if snapshot and (snapshot~=heldOffer or snapshot.here~=here or snapshot.token~=tostring(token)
        or not A.IsOpenCorrespondent or not A.IsOpenCorrespondent(token)) then return nil end
    if offerHasFigures(text) or not offerContinues(text) then return text end
    if snapshot and snapshot.text then return snapshot.text end
    return text
end
function A.SupplyFitOffer(terms, text, here, list)
    local scope=A.SupplyOfferScope(text,terms.ware,terms.wname)
    if scope.ambiguous then return nil,"your amount or price is not clear enough to sign",scope end
    local running
    for _,c in ipairs(list or {}) do if active(c) and c.stn==here.stn and c.ware==terms.ware then running=c;break end end
    if not scope.total and not scope.rate then
        local norm=(A.PhraseNorm and A.PhraseNorm(text)) or tostring(text or ""):lower()
        if running and (norm:find("extend",1,true) or norm:find("renew",1,true)) then scope.rate=running.per
        else return nil,"please state how much you offer, in all or each hour",scope end
    end
    local fit={};for k,v in pairs(terms) do fit[k]=v end
    local oldHours=running and math.max(0,running.hours-running.k) or 0
    if scope.hours then
        local available=scope.hours-((running and not scope.additional) and oldHours or 0)
        fit.hours=math.min(fit.hours,available)
    end
    if fit.hours<A.SUPPLY.MIN_H then return nil,"those hours cannot form or extend a standing contract",scope end
    local remaining=math.min(A.SUPPLY.MAX_H,oldHours+fit.hours)
    if scope.rate then fit.per=math.min(fit.per,scope.rate) end
    if scope.total then fit.per=math.min(fit.per,math.floor(scope.total/remaining)) end
    if fit.per<1 then return nil,"that total is too small for whole units over the standing contract's hours",scope end
    scope.fitted=fit.per~=terms.per or fit.hours~=terms.hours
    return fit,nil,scope
end
-- END CODEX SUPPLY-TERMS-1

-- An advance applies to one named ware in the live buyer's offer, even when the
-- normal supply fitter can infer a unit count without an explicit ware name.
function A.SupplyAdvanceOffer(text, here)
    local words = offerTokens(text)
    local selected
    for _, o in ipairs(here.offers) do
        for i = 1, #words do
            if offerWareEnd(words, i, o.ware, o.wname) then
                if selected then return nil end
                selected = o
                break
            end
        end
    end
    if not selected then return nil end
    local scope = A.SupplyOfferScope(text, selected.ware, selected.wname)
    if scope.advance and not scope.ambiguous and (scope.total or scope.rate) then return selected, scope end
end

-- DEC-199: the model must assent to the unchanged player's explicit, exact advance.
-- Neither a suggested amount nor an ordinary unit price grants permission to pay.
local function supplyAdvanceConsent(obj, offered, terms, here, text)
    local spoken = A.SupplyOfferScope(obj.reply, terms.ware, terms.wname)
    local amount = obj.supply.advance_cr
    if not offered.advance and amount == nil and not spoken.advance then return nil end
    if not offered.advance or obj.supply.agree ~= true or type(amount) ~= "number" or amount ~= offered.advance
        or (spoken.advance and (spoken.ambiguous or spoken.advance ~= amount)) then
        return nil, "the exact amount to be paid up front was not agreed"
    end
    local ware = A.SupplyAdvanceOffer(text, here)
    if not ware or ware.ware ~= terms.ware then return nil, "the advance needs one named ware that matches your offer" end
    return amount
end

local function holdRelease(ctx, reply, unsupportedAssent, unsupportedOffer)
    ctx._supplyReplyNote = "[No contract released: the current request and agreement did not confirm the same contract.]"
    log("SUPPLY release held: no matching current request and present agreement")
    local parts, changed = {}, false
    -- Keep independent parts of the manager's response, without carrying a false release claim.
    for sentence in tostring(reply or ""):gmatch("[^.!?]+[.!?]*") do
        local norm = A.PhraseNorm(sentence)
        if A.PhraseHit(norm, releaseCompleted, false)
            or (unsupportedAssent and A.PhraseHit(norm, releaseAccept, false))
            or (unsupportedOffer and A.PhraseStartHit(norm, releaseProposed)) then
            changed = true
        else
            parts[#parts + 1] = sentence:match("^%s*(.-)%s*$")
        end
    end
    if not changed then return false, nil, true end
    table.insert(parts, 1, unsupportedOffer and "I cannot confirm that release." or "The contract remains in force.")
    return false, table.concat(parts, " "), true
end

function A.SupplyOnReply(obj, ctx, token, text)
    if ctx and ctx.courier then return end   -- #821 the station at hand is the player's, not the recipient's: signed in person
    if type(obj) ~= "table" or type(ctx) ~= "table" then return false end
    -- CLAUDE AGENT-WAYS hook (BL-PORT-1 slice 2a, aic_errand.lua; review NOTE on the board): an errand taken by the commander's word
    if A.ErrandOnReply then pcall(A.ErrandOnReply, obj, ctx, token, text) end
    local release = obj.end_contract ~= nil and obj.end_contract ~= false and ctx.role == "manager"
    local termsOffered = type(obj.supply) == "table"
    local turn = obj._supplyReleaseTurn
    local h = ctx._supplyTurn
    -- A new native open publishes a new record, even for the same manager and station.
    local bound = type(h) == "table" and h == A._supplyHere and A.IsOpenCorrespondent and A.IsOpenCorrespondent(token)
    if not release and not termsOffered then
        if bound then
            if (turn and turn == releaseTurn and turn.offer) or releaseRequestSubject(text) then
                local agreed = supplyAgrees(obj.reply, true)
                if releaseCompleted and A.PhraseHit(A.PhraseNorm(obj.reply), releaseCompleted, false) then
                    return holdRelease(ctx, obj.reply, agreed)
                end
            end
            if rememberReleaseOffer(turn, h, token, text, obj.reply) == false then
                return holdRelease(ctx, obj.reply, supplyAgrees(obj.reply, true), true)
            end
            if supplyRefused(obj.reply) then closeSupplyOffer(ctx) end
            local held = holdUnrecordedSupply(obj,ctx,h,token,text)
            if held then return false, held, true end
        end
        return false
    end
    if release and bound then
        if not A._supplyHydrated then A.SupplyHydrate() end
        local current = not turn or (turn == releaseTurn and turn.here == h and turn.token == token)
        local target = current and requestedRelease(A._supply.list, h, obj.end_contract, text, turn and turn.offer)
        local agreed = supplyAgrees(obj.reply, true)
        if target and agreed then
            for _, clause in ipairs(A.PhraseSegments(A.PhraseNorm(obj.reply))) do
                if A.PhraseStartHit(clause.t, releaseAccept) then
                    local spoken, _, _, ambiguous = releaseCandidates(A._supply.list, h, clause.t)
                    if ambiguous or (spoken and spoken ~= target) then target = nil; break end
                end
            end
        end
        if not target or not agreed then return holdRelease(ctx, obj.reply, agreed) end
        local c = A.SupplyRelease(A._supply.list, h, target.ware, target)
        if not c then return holdRelease(ctx, obj.reply, true) end
        stopSupplierWatch(c)
        recordRenewal(c, "released", c.ended)
        save()
        if type(A._rg) == "table" and A._rg.token == tostring(token) then A._rg.released = c.id end   -- SPEC-BLUFF-01 G1 (aic_replygate.lua)
        say("[Contract released: " .. c.wname .. " to " .. c.sname .. ". Deliveries end by agreement. Any outstanding payments remain due.]")
        log("SUPPLY #" .. tostring(c.id) .. " released by " .. tostring(ctx.target))
        return false
    end
    if termsOffered and A.SUPPLY.ON == false then
        log("supply terms ignored - supply contracts are OFF (SETTINGS)")
        say("[No contract: no new supply contracts are being signed.]")   -- he may have said yes; the player reads that nothing was signed
        return heldSupply(obj, "I have not signed a new supply agreement.")
    end
    if ctx.role ~= "manager" then log("supply terms from a non-manager ignored") return false end
    if not bound then
        ctx._supplyReplyNote = "[No supply contract changed: the station manager's channel was no longer confirmed.]"
        log("SUPPLY reply ignored: original buyer channel no longer confirmed")
        if termsOffered then return heldSupply(obj, "I need to confirm our station records before I can confirm a change to those terms.") end
        return false
    end
    if not termsOffered then return false end
    local terms, why = A.SupplyValidate(obj.supply, h)
    local confirmation = terms and text
    -- A report that an agreement exists can confirm a new deal, but cannot renew a running one.
    if confirmation then
        for _, c in ipairs(A._supply.list) do
            if active(c) and c.stn == h.stn and c.ware == terms.ware then confirmation = nil break end
        end
    end
    local agreed = supplyAgrees(obj.reply, false, confirmation, obj.supply.agree)
    if not terms then
        log("SUPPLY terms refused: " .. why)
        say("[No contract: " .. why .. ".]")
        return heldSupply(obj, "I need to hold those terms. " .. why:gsub("^%l", string.upper) .. ".")
    end
    if not agreed then
        if supplyRefused(obj.reply) then closeSupplyOffer(ctx) end
        ctx._supplyReplyNote = "[Nothing is signed: the manager did not agree to those terms.]"
        -- CODEX SUPPLY-659-HOLD: keep the actual negotiation and expose its safe, unsigned terms.
        -- This preview never signs, pays or treats the model's figures as the player's authorization.
        local offerText = A.SupplyOfferText(ctx, h, token, text)
        local quote, why, offered
        if offerText then quote, why, offered = A.SupplyFitOffer(terms, offerText, h, A._supply.list) end
        if quote then
            local future = quote.hours
            for _, c in ipairs(A._supply.list or {}) do
                if active(c) and c.stn == h.stn and c.ware == quote.ware then
                    future = math.min(A.SUPPLY.MAX_H, math.max(0, c.hours - c.k) + quote.hours); break
                end
            end
            ctx._supplyReplyNote = ctx._supplyReplyNote .. "\n[Terms under discussion: " .. units(quote.per) .. " " .. quote.wname
                .. " each hour for " .. future .. " hours, " .. units(quote.per * future) .. " in all. Deliveries at the market price"
                .. " when they arrive, plus a " .. quote.prem .. "% premium. These terms are not signed.]"
            local spoken = A.SupplyOfferScope(obj.reply, quote.ware, quote.wname)
            local price = offered.price or spoken.price
            if price then ctx._supplyReplyNote = ctx._supplyReplyNote .. "\n[Price: " .. credits(price)
                .. " each was quoted; this is not a fixed unit price. The terms use market price plus the premium.]" end
        elseif why then
            ctx._supplyReplyNote = ctx._supplyReplyNote .. "\n[Before signing: " .. tostring(why) .. ".]"
        elseif not offerText then
            ctx._supplyReplyNote = ctx._supplyReplyNote .. "\n[Your offer changed while this reply was being prepared.]"
        end
        -- END CODEX SUPPLY-659-HOLD
        log("SUPPLY terms held: no present agreement in the manager's reply")
        -- CLAUDE (Codex paused) 611 COUNTER-OFFER-1 (Ken 2026-11-12): terms she names while saying she does NOT agree are her
        -- offer. An explicit "not agreed" is no claim of a signature, so her own words stay on screen with "Nothing is signed"
        -- beneath (live 608: agree = false counted as a claim and her counter-offer was replaced by a stock sentence). Words
        -- that falsely claim a signature are still replaced; a contradictory agree flag alone must not erase a truthful offer.
        if type(obj.reply) == "string" and obj.reply ~= "" and type(A.PhraseCompile) == "function"
            and not spokenSupplyClaim(obj) then
            log("SUPPLY terms held: the manager named terms and did not agree - her own words are shown")
            return false, nil, true
        end
        return heldSupply(obj, "I have not signed those terms. Our agreement is still open for discussion.")
    end
    -- CODEX SUPPLY-TERMS-1: validate the full projected obligation before changing any live agreement.
    text=A.SupplyOfferText(ctx,h,token,text)
    if text==nil then
        say("[Not signed: your offer changed while this reply was being prepared.]")
        return heldSupply(obj,"I have not signed those terms. Your newer offer needs its own agreement.")
    end
    local scoped, scopeWhy, offered = A.SupplyFitOffer(terms, text, h, A._supply.list)
    if not scoped then
        say("[Not signed: " .. tostring(scopeWhy) .. ".]")
        return heldSupply(obj, "I have not signed those terms. " .. tostring(scopeWhy):gsub("^%l", string.upper) .. ".")
    end
    terms = scoped
    local advance, advanceWhy = supplyAdvanceConsent(obj, offered, terms, h, text)
    if advanceWhy or (advance and not A.SupplyAdvanceOn()) then
        local reason = advanceWhy or "I cannot commit to that advance yet"
        say("[Not signed: " .. reason .. ".]")
        return false, "I have not signed a supply agreement. " .. reason:gsub("^%l", string.upper) .. ".", true
    end
    -- END CODEX SUPPLY-TERMS-1
    -- CONSERVATION (the conservation fix review, finding 2): a premium is a debt his FACTION pays from its treasury. One the census never
    -- assesses keeps none - every met hour would stand unpaid forever - so no premium is signed with it (he is told the fact; this is
    -- the backstop). Right after a load, before the first census, it cannot be told yet.
    if terms.prem > 0 then
        local payable, pw = A.SupplyPayable(h.fac)
        if not payable then
            local fn = (A.FacDisplay and A.FacDisplay(h.fname, h.fac, "The owner")) or tostring(h.fname or "The owner")   -- #85 never the raw id
            log("SUPPLY terms refused: a " .. terms.prem .. "% premium from " .. tostring(h.fac) .. " (" .. tostring(pw) .. ": no treasury picture)")
            say("[No contract: " .. ((pw == "never") and (fn .. " keeps no treasury to pay a premium from - only a contract with no premium can be signed")
                or (fn .. "'s treasury is still being counted - ask again in a few minutes")) .. ".]")
            return heldSupply(obj, "I have not signed those terms. A premium cannot be confirmed from our current treasury record.")
        end
    end
    if not A._supplyHydrated then A.SupplyHydrate() end
    if advance then
        local cap, why = A.SupplyAdvanceLimit(h, terms)
        local draft
        if not why then draft, why = A.SupplyAdvanceStage(h, terms, advance, cap, now(), ctx.target, token) end
        if not draft then
            say("[Not signed: " .. why .. ".]")
            return false, "I have not signed a supply agreement. " .. why:gsub("^%l", string.upper) .. ".", true
        end
        closeSupplyOffer(ctx)
        A.SupplyAdvanceDispatch(draft, A.SupplyAdvanceOn)
        say("[Advance pending: " .. credits(advance) .. ". The contract starts when payment is confirmed."
            .. " A short delivery with an unpaid balance can lower your standing with the creditor.]")
        return false, "I agree to those terms. I will confirm the contract when the advance is paid.", true
    end
    A._supply.n = (A._supply.n or 0) + 1
    local c, how = A.SupplySign(A._supply.list, h, terms, now(), A._supply.n)
    if not c then
        say("[No contract: " .. tostring(how) .. ".]") log("SUPPLY not signed: " .. tostring(how))
        return heldSupply(obj, "Those terms have not been signed. " .. tostring(how) .. ".")
    end
    closeSupplyOffer(ctx)
    c.mgr, c.mtk = tostring(ctx.target or ""), tostring(token or "")   -- 545: who signed it speaks for it when it ends
    recordRenewal(c, how, units(c.per) .. " units per hour, " .. (c.hours - c.k) .. " hours left, " .. c.prem .. "% premium")
    save()
    if type(A._rg) == "table" and A._rg.token == tostring(token) then A._rg.signed = c.id end   -- SPEC-BLUFF-01 G1 a real contract this turn (aic_replygate.lua)
    say("[Contract " .. how .. ": " .. units(c.per) .. " " .. c.wname .. " each hour to " .. c.sname .. ", " .. (c.hours - c.k)
        .. " hours, " .. c.prem .. "% premium from " .. tostring(c.fname) .. ". Deliveries are paid at market when they arrive.]")
    -- CODEX SUPPLY-TERMS-1: the record corrects fitted quantities and any fixed-price claim, in the existing channel.
    if offered.total or offered.fitted then
        say("[Signed: " .. units(c.per) .. " " .. c.wname .. " an hour for " .. (c.hours-c.k) .. " hours, "
            .. units(c.per*(c.hours-c.k)) .. " in all" .. (offered.total and (", inside the " .. units(offered.total) .. " you offered") or ", fitted to your offer") .. ".]")
    end
    local spoken = A.SupplyOfferScope(obj.reply, terms.ware, terms.wname)
    local quoted = offered.price or spoken.price
    if quoted then
        say("[Price: " .. credits(quoted) .. " each was quoted. This contract does not fix that price: deliveries are paid at the market price when they arrive, with a "
            .. c.prem .. "% premium under this agreement. A fixed unit price is not promised.]")
    end
    -- END CODEX SUPPLY-TERMS-1
    log("SUPPLY " .. how .. " #" .. tostring(c.id) .. ": " .. c.per .. "/h " .. c.ware .. " to " .. c.stn .. " (" .. c.fac .. ") for " .. c.hours .. " h, premium " .. c.prem .. "%")
    return true
end

-- Close by the normal ledger path, whether from the live poll or an earlier queued sale.
local function closeThrough(t)
    local closed = A.SupplyClose(A._supply.list, t, function(fac)
        local pic = A._strat and A._strat[fac]
        return type(pic) == "table" and pic.relp or nil
    end)
    if #closed == 0 then return end
    for _, x in ipairs(closed) do
        local c = x.c
        if x.war or x.gone or x.terminal then
            stopSupplierWatch(c)
            recordRenewal(c, c.state, c.ended)
        end
        if x.war then
            notify("[Supply] Your contract to supply " .. c.sname .. " ended: we are at war with " .. tostring(c.fname) .. ".")
        elseif x.gone then
            notify("[Supply] Your contract to supply " .. c.sname .. " ended: the station is gone.")
        elseif x.idle then
            notify("[Supply] " .. c.wname .. " to " .. c.sname .. ": hour " .. x.k .. " - the station needed none.")
        elseif x.met then
            notify("[Supply] " .. c.wname .. " to " .. c.sname .. ": hour " .. x.k .. " met (" .. units(x.cur) .. " delivered).")
            if x.due > 0 then
                -- CONSERVATION P1 (rulings check 18b): the hour's premium is a DEBT the buyer owes him. MD records it (Supply_pay ->
                -- md.aic_contracts Owe_signal) and Contract_pay pays it at the cap aic_reward.lua gives when MD asks - its treasury, with
                -- the Faction treasuries OFF too; what it cannot pay stands. No cap goes from here: the old one was -1 (no cap at all)
                -- with the treasuries OFF, and a real account was then drawn twice.
                c.owed = c.owed + x.due
                pcall(function() AddUITriggeredEvent("ai_influence", "supply_pay", { fac = c.fac, amt = x.due, ref = tostring(c.id), k = x.k,
                    title = "the " .. tostring(c.wname) .. " premium for hour " .. x.k .. " at " .. tostring(c.sname) }) end)
            end
        else
            local shortText = "[Supply] " .. c.wname .. " to " .. c.sname .. ": hour " .. x.k .. " SHORT - " .. units(x.cur) .. " of " .. units(c.per) .. " delivered."
            -- 545: the manager says it; the hour that breaks the contract is told once, by the broken message below
            -- 552 (live 551: a contract that ENDED on a short hour sent the closing message and a short-hour message that called it a
            -- breach): any hour that ends the contract is told once, by the ending
            if x.terminal then notify(shortText) else managerSays(c, x, "short", shortText) end
        end
        if x.terminal == "broken" then
            managerSays(c, x, "broken", "[Supply] The " .. c.wname .. " contract with " .. c.sname .. " is broken: " .. A.SUPPLY.SHORTS .. " hours short in a row.")
            storyNote(c, false)
        elseif x.terminal == "done" then
            local gr = A.SupplyDoneGrade(c)
            local doneTail = (gr.short > 0 and gr.idle > 0 and (" (" .. gr.short .. " short, " .. gr.idle .. " needed none)."))
                or (gr.short > 0 and (" (" .. gr.short .. " short)."))
                or (gr.idle > 0 and (" (" .. gr.idle .. " needed none).")) or "."
            managerSays(c, x, "done", "[Supply] The " .. c.wname .. " contract with " .. c.sname .. " is complete: " .. c.met .. " of " .. c.k .. " hours met" .. doneTail)
            storyNote(c)
        elseif x.terminal == "lapsed" then notify("[Supply] The " .. c.wname .. " contract with " .. c.sname .. " has lapsed after consecutive periods with no recorded buy demand.") end
        log("SUPPLY #" .. tostring(c.id) .. " hour " .. x.k .. ": " .. (x.war and "WAR" or (x.gone and "STATION GONE" or (x.idle and "not needed"
            or (x.met and ("met, premium due " .. x.due) or ("short " .. tostring(x.cur) .. "/" .. tostring(x.target or c.per)))))) .. " -> " .. (x.state or c.state))
    end
    save()
end

local function countTrade(trade)
    if A.SupplyDeliver(A._supply.list, trade.stn, trade.fac, trade.ware, trade.amt, trade.unit, trade.at) == 0 then return end
    save()
    log("SUPPLY delivery: " .. tostring(trade.amt) .. " " .. tostring(trade.ware) .. " to " .. tostring(trade.stn) .. " counted")
end

-- A native sale already reached Lua. Keep its arrival time, not the time its delayed saved read finishes.
replayPendingTrades = function()
    local pending = A._supplyPendingTrades
    if not pending then return end
    A._supplyPendingTrades = nil
    for _, trade in ipairs(pending) do
        closeThrough(trade.at)
        countTrade(trade)
    end
end

local function ensureBuildContainers()
    A._supply = A._supply or { list = {}, n = 0 }
    A._supply.buildList = A._supply.buildList or {}
    A._supply.buildSeq = A._supply.buildSeq or {}
    A._supply.buildSeqOrder = A._supply.buildSeqOrder or {}
end

replayPendingBuildTrades = function()
    local pending = A._buildPendingTrades
    if not pending or not A._supplyBoardReady then return end
    local on = A.SupplyBuildOn()
    if on == nil then return end
    A._buildPendingTrades = nil
    if on ~= true then return end
    ensureBuildContainers()
    local savedAny = false
    for _, item in ipairs(pending) do
        local ok = A.SupplyBuildDeliver(A._supply.buildList, A._supply.buildSeq, A._supply.buildSeqOrder, item.q, item.at)
        if ok then savedAny = true end
    end
    if savedAny then save() end
end

function A.SupplyBuildTradeIn(param)
    local raw = tostring(param or "")
    local head, sname, fname, wname, ship = raw:match("^(.-)||sname=(.-)||fname=(.-)||wname=(.-)||ship=(.*)$")
    local q = {}
    for k, v in (head or raw):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    if head then
        q.sname = sname:gsub("|", " ")
        q.fname = fname:gsub("|", " ")
        q.wname = wname:gsub("|", " ")
        q.ship = ship:gsub("|", " ")
    end
    if q.mode ~= "build" or tostring(q.isknown or "1") ~= "1" then return false, "not known build sale" end
    if not q.bs or q.bs == "" or not q.stn or q.stn == "" or q.bs == q.stn
        or not q.fac or q.fac == "" or q.fac == "player" or not q.ware or q.ware == ""
        or (tonumber(q.amt) or 0) < 1 or (tonumber(q.unit) or 0) < 1 or (tonumber(q.total) or 0) < 1
        or not tonumber(q.seq) or tonumber(q.seq) < 1 or tonumber(q.seq) % 1 ~= 0 then
        return false, "invalid build trade"
    end
    local on = A.SupplyBuildOn()
    if on == false then return false, "off" end
    if not A._supplyBoardReady or on == nil then
        A._buildPendingTrades = A._buildPendingTrades or {}
        if #A._buildPendingTrades < 32 then
            A._buildPendingTrades[#A._buildPendingTrades + 1] = { q = q, at = now() }
        end
        if not A._supplyHydrated then A.SupplyHydrate() end
        return false, "queued"
    end
    ensureBuildContainers()
    local ok, recOrWhy = A.SupplyBuildDeliver(A._supply.buildList, A._supply.buildSeq, A._supply.buildSeqOrder, q, now())
    if not ok then return false, recOrWhy end
    save()
    log("BUILD SUPPLY delivery: " .. tostring(q.amt) .. " " .. tostring(q.ware) .. " to buildstorage " .. tostring(q.bs)
        .. " (parent " .. tostring(q.stn) .. ", " .. tostring(q.fac) .. ", seq=" .. tostring(q.seq) .. ")")
    return true, recOrWhy
end

-- the poll: close hours that ended; ask the buyer to pay the premium it owes
function A.SupplyTick()
    A.SupplyAdvancePoll()
    if A._supplySay then A.SupplySayFlush() end
    if not A._supplyHydrated then A.SupplyHydrate() return end
    if not A._supplyBoardReady then return end
    if A._buildPendingTrades then replayPendingBuildTrades() end
    local t = now()
    if t <= 0 then return end
    for _, c in ipairs(A._supply.list) do   -- #789 at the start of each hour: what does the station still want?
        if active(c) and (c.needK or -1) ~= c.k then
            c.needK = c.k
            pcall(function() AddUITriggeredEvent("ai_influence", "supply_need", { stn = c.stn, ware = c.ware, ref = tostring(c.id) }) end)
        end
    end
    closeThrough(t)
    A.SupplySharePoll()
end

-- CONSERVATION P1: the contracts ledger paid (some of) an hour's premium (job sup_<contract id>_<hour>). aic_reward.lua draws the
-- buyer's reserve; this keeps only the contract's own record - what it paid, what it still owes (the faction's memory line).
-- CLAUDE (Codex paused) 541 PROCESS-EFF-1 (3): DEBUG "close this hour now". Each active contract's clock is moved so its current hour
-- ends at this moment, then the real tick runs: what was really delivered decides met or short, exactly as on the hour. The schedule
-- moves, never the outcome. Behind SETTINGS > OTHER > Test commands.
function A.SupplyHourNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if not A._supplyHydrated then A.SupplyHydrate() return false, "the contracts are still loading - press again" end
    local t, n = now(), 0
    if t <= 0 then return false, "no game clock yet" end
    for _, c in ipairs(A._supply.list) do
        if active(c) then
            local ends = c.t0 + (c.k + 1) * A.SUPPLY.PERIOD_S
            if ends > t then c.t0 = c.t0 - (ends - t) end
            n = n + 1
        end
    end
    if n == 0 then return false, "no active supply contract" end
    log("SUPPLY DEBUG RUN NOW: this hour closed now for " .. n .. " contract(s)")
    save()
    A.SupplyTick()
    return true, n .. " contract(s): this hour closed now"
end
local function recountUnpaid(c)
    local n = 0
    for _, v in pairs(type(c.unpaidK) == "table" and c.unpaidK or {}) do
        if (tonumber(v) or 0) > 0 then n = n + 1 end
    end
    c.unpaid = n
    return n
end

local function checkUnpaidDefault(c, owedAfter)
    local n = recountUnpaid(c)
    local maxU = tonumber(A.SUPPLY and A.SUPPLY.UNPAID_MAX) or 3
    if not active(c) or n < maxU then return false end
    local prevOwed = c.owed
    if owedAfter ~= nil then c.owed = owedAfter end
    c.state, c.ended = "defaulted", "ended - buyer unpaid (" .. n .. " hours)"
    stopSupplierWatch(c)
    recordRenewal(c, c.state, c.ended)
    local buyer = (A.FacDisplay and A.FacDisplay(c.fname, c.fac, "The buyer")) or c.fname
    managerSays(c, { k = c.k, cur = 0 }, "defaulted",
        "[Supply] Your " .. tostring(c.wname) .. " contract with " .. tostring(c.sname) .. " ended: "
        .. tostring(buyer) .. " failed to pay premiums for " .. n .. " met hours. Owed premiums remain on their ledger.")
    if A.HarmRecord then
        pcall(A.HarmRecord, { k = "supply_unpaid", by = c.fac, on = "player", val = c.owed, src = "lua:supply", vs = 1, dk = "sup_unpaid:" .. tostring(c.id) })
    end
    log("SUPPLY #" .. tostring(c.id) .. " ended by buyer default (" .. n .. " confirmed unpaid hours; still owed " .. tostring(c.owed) .. ")")
    c.owed = prevOwed
    return true
end

function A.SupplyInKind(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    if q.kind ~= "supply" then return false end
    local job = tostring(q.job or "")
    local ref = job:match("^sup_(%d+)_")
    local hk = job:match("^sup_%d+_([%w]+)$")
    local val = math.floor(tonumber(q.value) or 0)
    local left = (q.left ~= nil and q.left ~= "") and math.floor(tonumber(q.left) or 0) or nil
    if not ref or val <= 0 then return false end
    if not A._supplyHydrated then A.SupplyHydrate() end
    local tag = tostring(q.tag or "")
    for _, c in ipairs(A._supply.list) do
        if tostring(c.id) == ref then
            if tag ~= "" then
                c.ikTags = c.ikTags or {}
                for _, t in ipairs(c.ikTags) do
                    if t == tag then return false end
                end
                c.ikTags[#c.ikTags + 1] = tag
                while #c.ikTags > 24 do table.remove(c.ikTags, 1) end
            end
            c.owed = math.max(0, c.owed - val)
            c.unpaidK = type(c.unpaidK) == "table" and c.unpaidK or {}
            if hk and hk ~= "" then
                if (left ~= nil and left <= 0) or c.owed <= 0 then
                    c.unpaidK[tostring(hk)] = nil
                elseif left ~= nil and left > 0 and c.unpaidK[tostring(hk)] then
                    c.unpaidK[tostring(hk)] = left
                end
            end
            if c.owed <= 0 then c.unpaidK = {} end
            recountUnpaid(c)
            save()
            log("SUPPLY #" .. ref .. " settled in goods: " .. val .. " Cr (still owed " .. c.owed .. ")")
            return true
        end
    end
    return false
end

function A.SupplyPaid(param)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    if q.kind ~= "supply" then return false end
    local job = tostring(q.job or "")
    local ref = job:match("^sup_(%d+)_")
    local hk = job:match("^sup_%d+_([%w]+)$")
    local paid = math.floor(tonumber(q.paid) or 0)
    local left = (q.left ~= nil and q.left ~= "") and math.floor(tonumber(q.left) or 0) or nil
    if not ref or (paid <= 0 and left == nil) then return false end
    if not A._supplyHydrated then A.SupplyHydrate() end
    local pid = tostring(q.pid or "")
    for _, c in ipairs(A._supply.list) do
        if tostring(c.id) == ref then
            -- MD sends a payment again until the reserve draw is acknowledged (the conservation fix review): booked here once
            if paid <= 0 then
                c.unpaidK = type(c.unpaidK) == "table" and c.unpaidK or {}
                if hk and hk ~= "" then
                    if left ~= nil and left > 0 and c.owed > 0 then
                        c.unpaidK[tostring(hk)] = left
                    else
                        c.unpaidK[tostring(hk)] = nil
                    end
                end
                if c.owed <= 0 then c.unpaidK = {} end
                checkUnpaidDefault(c)
                save()
                log("SUPPLY #" .. ref .. " premium unpaid for hour " .. tostring(hk or "?") .. ": left=" .. tostring(left) .. " (unpaid hours=" .. tostring(c.unpaid or 0) .. ")")
                return true
            end
            if pid ~= "" then
                c.pids = c.pids or {}
                for _, p in ipairs(c.pids) do
                    if p == pid then log("SUPPLY #" .. ref .. " premium " .. pid .. " is booked already (sent again)") return false end
                end
                c.pids[#c.pids + 1] = pid
                while #c.pids > 24 do table.remove(c.pids, 1) end
            end
            local nextOwed = math.max(0, c.owed - paid)
            c.unpaidK = type(c.unpaidK) == "table" and c.unpaidK or {}
            if hk and hk ~= "" then
                if left ~= nil and left > 0 and nextOwed > 0 then
                    c.unpaidK[tostring(hk)] = left
                elseif (left ~= nil and left <= 0) or nextOwed <= 0 then
                    c.unpaidK[tostring(hk)] = nil
                end
            end
            if nextOwed <= 0 then c.unpaidK = {} end
            checkUnpaidDefault(c, nextOwed)
            c.paid = c.paid + paid
            c.owed = math.max(0, c.owed - paid)
            save()
            log("SUPPLY #" .. ref .. " premium paid: " .. paid .. " Cr by " .. tostring(q.fac) .. " (it still owes " .. c.owed .. ")")
            return true
        end
    end
    return false
end

-- CODEX DEC-199: called by the accepted-offer owner once its exact amount and cap are known.
local function advanceTerms(q)
    if type(q) ~= "table" then return nil end
    for _, k in ipairs({"ref", "fac", "station", "ware"}) do
        if type(q[k]) ~= "string" or not q[k]:match("^[%w_.-]+$") then return nil end
    end
    local amt, units, due = tonumber(q.amt), tonumber(q.units), tonumber(q.due)
    if q.fac == "player" or not amt or amt < 1 or amt > 50000000 or amt ~= math.floor(amt)
        or not units or units < 1 or units > 1000000000 or units ~= math.floor(units)
        or not due or due ~= due or due <= 0 or due >= math.huge then return nil end
    return {ref=q.ref, fac=q.fac, station=q.station, ware=q.ware, amt=amt, units=units, due=due}
end
-- A staged offer occupies its slot but earns no premium and accepts no deliveries.
-- It becomes a running contract only from the exact native funding receipt.
function A.SupplyAdvanceStage(here, terms, amount, cap, t, manager, token)
    if not A._supplyBoardReady or not A.LoadCard then return nil, "our supply records are not ready" end
    local id = (A._supply.n or 0) + 1
    local advance = advanceTerms({ref="SA" .. tostring(id), fac=here.fac, station=here.stn, ware=terms.ware,
        amt=amount, units=terms.per * terms.hours, due=t + terms.hours * A.SUPPLY.PERIOD_S})
    if not advance or type(cap) ~= "number" or cap ~= math.floor(cap) or cap < advance.amt or cap > 50000000 then
        return nil, "the amount exceeds our advance limit"
    end
    local list = {}
    for i, c in ipairs(A._supply.list) do list[i] = c end
    local c, why = A.SupplySign(list, here, terms, t, id, advance)
    if not c then return nil, why end
    c.mgr, c.mtk, c.advanceCap = tostring(manager or ""), tostring(token or ""), cap
    local old = A._supply
    A._supply = { n = id, list = list, buildList = old.buildList, buildSeq = old.buildSeq, buildSeqOrder = old.buildSeqOrder }
    if save() ~= true then
        A._supply = old
        return nil, "we could not record the advance agreement"
    end
    return c
end

local advanceContractFields = {"id", "fac", "stn", "ware", "t0", "per", "hours", "prem", "unit", "need", "mgr", "mtk", "advanceCap"}
function A.SupplyAdvanceReadStage(c, callback)
    if not c or not awaitingAdvance(c) or not A.LoadCard or type(callback) ~= "function" then return false end
    local advance = advanceTerms(c.advance)
    if not advance then return false end
    local snapshot = {}
    for _, field in ipairs(advanceContractFields) do snapshot[field] = c[field] end
    local function matches(row)
        if not awaitingAdvance(row) or type(row.advance) ~= "table" then return false end
        for _, field in ipairs(advanceContractFields) do
            if row[field] ~= snapshot[field] then return false end
        end
        for k, v in pairs(advance) do if row.advance[k] ~= v then return false end end
        return true
    end
    local function current()
        if not A._supplyBoardReady or not matches(c) then return false end
        for _, live in ipairs(A._supply.list) do if live == c then return true end end
        return false
    end
    A.LoadCard(TOKEN, function(card, _, reason)
        if reason == "ok" and type(card) == "table" and type(card.list) == "table" and current() then
            for _, row in ipairs(card.list) do
                if matches(row) then callback(advance, snapshot.advanceCap, current); return end
            end
        end
        callback(nil)
    end)
    return true
end

local function fundAdvance(t, cap, current)
    if not A.TreasuryAdvanceReserve or not A.TreasuryAdvanceReadHold or not AddUITriggeredEvent
        or not current() then return false end
    if not A.TreasuryAdvanceReserve(t, cap, true) then return false end
    return A.TreasuryAdvanceReadHold(t, function(amount)
        if amount and current() then
            pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_fund",
                {ref=t.ref, fac=t.fac, stn=t.station, ware=t.ware, amount=amount, units=t.units, due=t.due})
        end
    end)
end

local advanceAttempt = setmetatable({}, {__mode="k"})
function A.SupplyAdvanceDispatch(c, allowed)
    if allowed and not allowed() then return false end
    if allowed then advanceAttempt[c] = now() end
    return A.SupplyAdvanceReadStage(c, function(terms, cap, current)
        if not terms then return end
        fundAdvance(terms, cap, function() return current() and (not allowed or allowed()) end)
    end)
end
function A.SupplyAdvanceReadFunding(accepted)
    local t = advanceTerms(accepted)
    if not t or not AddUITriggeredEvent then return false end
    return pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_read",
        {ref=t.ref, stn=t.station, ware=t.ware, funding=1})
end
local function advanceContract(list, terms)
    for _, c in ipairs(list) do
        local a = type(c) == "table" and c.advance
        if type(a) == "table" and a.ref == terms.ref then
            for k, v in pairs(terms) do if a[k] ~= v then return nil end end
            return c
        end
    end
end

local function advanceReceiptMatches(c, paid)
    return c and ((awaitingAdvance(c) and c.advancePaid == nil) or c.advancePaid == paid)
end

function A.SupplyAdvanceFundingReceipt(param)
    if not A._supplyBoardReady or not A.LoadCard or not A.TreasuryAdvanceSettle
        or not A.TreasuryAdvanceReadBooked or not AddUITriggeredEvent then return false end
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local t = advanceTerms({ref=q.ref, fac=q.fac, station=q.stn, ware=q.ware, amt=q.asked, units=q.units, due=q.due})
    local paid, debit, reserved = tonumber(q.paid), tonumber(q.debit), tonumber(q.reserved)
    if not t or not paid or not debit
        or (q.acct ~= "0" and q.acct ~= "1")
        or reserved ~= (q.acct == "0" and t.amt or 0)
        or ((q.source == "unfunded" or q.source == "refused") and (paid ~= 0 or debit ~= 0))
        or (q.source == "funded" and (paid ~= t.amt or debit ~= (q.acct == "1" and paid or 0)))
        or (q.source ~= "unfunded" and q.source ~= "funded" and q.source ~= "refused") then return false end
    local c = advanceContract(A._supply.list, t)
    if not advanceReceiptMatches(c, paid) or not A.TreasuryAdvanceSettle(t.ref, t.fac, paid, q.acct, t) then return false end
    return A.TreasuryAdvanceReadBooked(t, paid, q.acct, function(booked)
        if not booked or advanceContract(A._supply.list, t) ~= c or not advanceReceiptMatches(c, paid) then return end
        local oldState, oldPaid = c.state, c.advancePaid
        if awaitingAdvance(c) then
            c.state = (paid > 0) and "active" or "unfunded"
            c.advancePaid = paid
        end
        if save() ~= true then
            c.state, c.advancePaid = oldState, oldPaid
            return
        end
        A.LoadCard(TOKEN, function(card, _, reason)
            if reason ~= "ok" or type(card) ~= "table" or type(card.list) ~= "table" then return end
            local saved = advanceContract(card.list, t)
            if not saved or saved.advancePaid ~= paid or awaitingAdvance(saved) then return end
            pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_booked",
                {ref=t.ref, fac=t.fac, stn=t.station, ware=t.ware, asked=t.amt, units=t.units, due=t.due,
                 paid=paid, acct=tonumber(q.acct), debit=debit, reserved=reserved})
        end)
    end)
end

function A.SupplyAdvancePoll()
    if not A.TreasuryHydrate or not AddUITriggeredEvent then return end
    A.TreasuryHydrate()
    local draws = A._treasLoaded and A._treasL and A._treasL.advanceDraws
    if draws and next(draws) then pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_process") end
    if not A._treasLoaded or not A._supplyBoardReady then return end
    local t = now()
    for _, c in ipairs(A._supply.list) do
        if awaitingAdvance(c) and c.advance then
            local draw = draws and draws[c.advance.ref]
            if not draw and t >= c.advance.due then
                c.state = "unfunded"
                if save() ~= true then c.state = "funding" end
                return
            end
            if (not draw or draw.paid == nil) and A.SupplyAdvanceOn() and t - (advanceAttempt[c] or -60) >= 30 then
                A.SupplyAdvanceDispatch(c, A.SupplyAdvanceOn)
                return
            end
        end
    end
end
function A.SupplyAdvanceSaleReceipt(param)
    if not A.TreasuryAdvanceRecover or not A.TreasuryAdvanceReadOffset or not AddUITriggeredEvent then return false end
    local q = {}
    for k,v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local serial, asked = tonumber(q.sale), tonumber(q.asked)
    local debited, received = tonumber(q.debited), tonumber(q.received)
    if q.recovery ~= "settled" or not asked or not debited or not received
        or debited < 0 or debited > asked or (q.account ~= "1" and q.account ~= "0")
        or received ~= (q.account == "1" and debited or 0) then return false end
    local offset = A.TreasuryAdvanceRecover(q.ref, q.fac, q.stn, q.ware, serial, debited, q.account)
    if not offset then return false end
    return A.TreasuryAdvanceReadOffset(q.ref, offset, function(confirmed)
        if not confirmed then return end
        pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_ack",
            {ref=q.ref, fac=q.fac, stn=q.stn, ware=q.ware, sale=serial,
             debited=debited, received=received, acct=tonumber(q.account)})
    end)
end

function A.SupplyAdvanceReadClose(accepted)
    local t = advanceTerms(accepted)
    if not t or not AddUITriggeredEvent then return false end
    return pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_read",
        {ref=t.ref, stn=t.station, ware=t.ware, closing=1})
end
function A.SupplyAdvanceCloseReceipt(param)
    if not A.TreasuryAdvanceClose or not A.TreasuryAdvanceReadClose or not AddUITriggeredEvent then return false end
    local q = {}
    for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    local t = advanceTerms({ref=q.ref, fac=q.fac, station=q.stn, ware=q.ware, amt=q.asked, units=q.units, due=q.due})
    local paid, recovered, outstanding, delivered = tonumber(q.paid), tonumber(q.recovered), tonumber(q.outstanding), tonumber(q.got)
    if not t or not paid or not recovered or not outstanding or not delivered
        or not A.PayAmount(outstanding) or A.PayAmount(paid-recovered) ~= A.PayAmount(outstanding) then return false end
    local closure = A.TreasuryAdvanceClose(t, paid, delivered, recovered, q.state)
    if not closure then return false end
    return A.TreasuryAdvanceReadClose(t, closure, function(stored)
        if not stored then return end
        local standing = (q.state == "short" and outstanding > 0 and A.LoanMarkDelta) and A.LoanMarkDelta(outstanding) or 0
        pcall(AddUITriggeredEvent, "ai_influence", "supply_advance_ack",
            {closing=1, ref=t.ref, fac=t.fac, stn=t.station, ware=t.ware, units=t.units, due=t.due,
             state=q.state, paid=paid, got=delivered, recovered=recovered, outstanding=outstanding, standing=standing})
    end)
end

if RegisterEvent then
    RegisterEvent("AIChat.supply_advance_sale", function(_, p) A.SupplyAdvanceSaleReceipt(p) end)
    RegisterEvent("AIChat.supply_advance_close", function(_, p) A.SupplyAdvanceCloseReceipt(p) end)
    RegisterEvent("AIChat.supply_advance_funding", function(_, p) A.SupplyAdvanceFundingReceipt(p) end)
    -- CLAUDE (X4_Forge flagged it raised with no listener): the plain read is MD's state readback of one advance (supplygate
    -- reads it; a diagnosis can ask for it). Read-only here: it is logged, never booked - funding, sale and closing receipts
    -- keep their own listeners above.
    RegisterEvent("AIChat.supply_advance_read", function(_, p)
        local q = {}
        for k, v in tostring(p or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
        log("advance state ref=" .. tostring(q.ref) .. " " .. tostring(q.fac) .. " " .. tostring(q.ware) .. " at " .. tostring(q.stn)
            .. ": " .. tostring(q.state) .. ", paid " .. tostring(q.paid) .. ", delivered " .. tostring(q.got) .. "/" .. tostring(q.units))
    end)
    RegisterEvent("AIChat.worldsync_fac", function(_, p) A.WorldsyncFacIn(p) end)
    RegisterEvent("AIChat.strat_picture", function(_, p)
        local fac = tostring(p or ""):match("|fac=([^|]*)") or tostring(p or ""):match("^fac=([^|]*)") or ""
        if fac ~= "" and A._worldsyncRel then A._worldsyncRel[fac] = nil end
    end)
    RegisterEvent("AIChat.sync_relations", function(_, p)
        local sid = tostring(p or ""):match("save_id=([^|]*)||")
        if sid and sid ~= "" then syncSaveScope(sid) end
    end)
    RegisterEvent("AIChat.mod_reset", function() A._worldsyncSaveId = nil; A._worldsyncRel = nil end)
    RegisterEvent("AIChat.close", function() A._supplyHere = nil; A._groundNow = nil; heldOffer=nil; releaseTurn, releaseOffer = nil, nil end)
    RegisterEvent("AIChat.supply_share_receipt", function(_, p) A.SupplyShareReceipt(p) end)
    RegisterEvent("AIChat.comms_delivered", function(_, p) A.SupplyShareDelivered(p) end)
    RegisterEvent("AIChat.supply_here", function(_, param)
        A._groundNow = nil   -- CODEX CONVO-GROUND-1: this correspondent has not had a trade turn yet.
        heldOffer=nil   -- a new native open, even for the same buyer, starts a new channel
        releaseTurn, releaseOffer = nil, nil
        A._supplyHere = A.SupplyHereParse(param)
        if A._supplyHere then
            A.SupplyRefreshRel(A._supplyHere.fac)
            log("station at hand: " .. A._supplyHere.sname .. " (" .. A._supplyHere.fac .. "), " .. #A._supplyHere.offers .. " buy offer(s)")
        end
    end)
    RegisterEvent("AIChat.supply_trade", function(_, param)
        local q = {}
        for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
        if not q.stn or not q.fac or q.fac == "" or not q.ware or (tonumber(q.amt) or 0) <= 0 then return end
        if A._supplyBoardReady then
            countTrade(q)
        else
            q.at = now()
            A._supplyPendingTrades = A._supplyPendingTrades or {}
            A._supplyPendingTrades[#A._supplyPendingTrades + 1] = q
            if not A._supplyHydrated then A.SupplyHydrate() end
        end
    end)
    RegisterEvent("AIChat.build_supply_trade", function(_, param)
        local ok, err = pcall(A.SupplyBuildTradeIn, param)
        if not ok then log("build_supply_trade failed: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.supply_need", function(_, param)   -- #789
        local q = {}
        for k, v in tostring(param or ""):gmatch("([%w_-]+)=([^|]*)") do q[k] = v end
        for _, c in ipairs(A._supply.list) do
            if tostring(c.id) == tostring(q.ref) and active(c) then
                if q.ok == "1" then
                    c.need, c.lvl = math.floor(tonumber(q.amt) or 0), tonumber(q.lvl)
                    log("SUPPLY #" .. tostring(c.id) .. " hour " .. (c.k + 1) .. ": the station wants " .. c.need .. " " .. c.ware .. " (stock " .. tostring(q.lvl) .. "% short)")
                elseif q.ok == "0" then
                    c.gone = true
                end
                save()
            end
        end
    end)
    -- the premium is paid by md Contract_pay, which announces it (a shortfall too); the reserve is drawn by aic_reward.lua, once
    RegisterEvent("AIChat.contract_paid", function(_, param)
        local ok, err = pcall(A.SupplyPaid, param)
        if not ok then log("contract_paid failed: " .. tostring(err)) end
    end)
    RegisterEvent("AIChat.contract_inkind", function(_, param)
        local ok, err = pcall(A.SupplyInKind, param)
        if not ok then log("contract_inkind failed: " .. tostring(err)) end
    end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.SupplyHydrate) end   -- #781 never write before the read
-- #796b read at load: a real sale right after a /reloadui must find its contract (an empty list would drop the delivery)
pcall(A.SupplyHydrate)
log("aic_supply.lua loaded")
