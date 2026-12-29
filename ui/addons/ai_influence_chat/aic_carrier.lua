-- aic_carrier.lua - SPEC-CARRIER-STANDOFF-1 S1 (GEMINI): carrier standoff & wing recall state,
-- fighter-pilot + captain-command evasion tiers, tenet parsing, opord verb mapping, read-only view,
-- officer calls/voiced INBOX reports, clean-sortie honours, and after-action doctrine lessons.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][CARRIER] " .. tostring(msg)) end
end

local TOKEN = "aic_carrier"
local MAX_EVENTS = 30
A.CARRIER_V = 1
A.CARRIER = A.CARRIER or { on = true, share = 70, hull = 50, predock = true }
A._carrier = A._carrier or { hydrated = false, loading = false, dirty = false, carriers = {}, events = {}, lessons = {} }

A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.carrier = A.VOICE_FAMILY.carrier or { cap = 3, cat = "MILITARY", tag = "CARRIER" }

local function nowSec()
    if A.GameSeconds then
        local ok, v = pcall(A.GameSeconds)
        if ok and tonumber(v) then return math.floor(tonumber(v)) end
    end
    if GetCurTime then
        local ok, v = pcall(GetCurTime)
        if ok and tonumber(v) then return math.floor(tonumber(v)) end
    end
    return 0
end

local function parsePipe(param)
    local out = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then
            out[pair:sub(1, eq - 1)] = pair:sub(eq + 1)
        end
    end
    return out
end

local function copyTable(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do
        out[k] = (type(v) == "table") and copyTable(v) or v
    end
    return out
end

local function eventKey(e)
    return tostring(e.op or "") .. ":" .. tostring(e.shipid or "") .. ":" .. tostring(math.floor(tonumber(e.at) or 0)) .. ":" .. tostring(e.wingid or "")
end

local function trimEvents(list)
    while #list > MAX_EVENTS do
        table.remove(list)
    end
end

local function save()
    local S = A._carrier
    if not (S and S.hydrated) or not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v = A.CARRIER_V
    c.carriers = copyTable(S.carriers or {})
    c.events = copyTable(S.events or {})
    c.lessons = copyTable(S.lessons or {})
    S.dirty = false
    A.StoreCard(TOKEN, c)
end

-- #781 pure GuardStore merge: keeps live pre-hydration events newest-first alongside persisted card state.
function A.CarrierMerge(S, card)
    S = S or A._carrier
    local mergedCarriers = {}
    if type(card) == "table" and type(card.carriers) == "table" then
        for sid, row in pairs(card.carriers) do
            if type(row) == "table" then mergedCarriers[tostring(sid)] = copyTable(row) end
        end
    end
    for sid, row in pairs(S.carriers or {}) do
        if type(row) == "table" then
            local prev = mergedCarriers[tostring(sid)]
            if not prev or (tonumber(row.at) or 0) >= (tonumber(prev.at) or 0) then
                mergedCarriers[tostring(sid)] = copyTable(row)
            end
        end
    end
    local mergedEvents, seen = {}, {}
    local function pushEv(ev)
        if type(ev) ~= "table" then return end
        local k = eventKey(ev)
        if k == "::0:" or seen[k] then return end
        seen[k] = true
        mergedEvents[#mergedEvents + 1] = copyTable(ev)
    end
    for _, ev in ipairs(S.events or {}) do pushEv(ev) end
    if type(card) == "table" and type(card.events) == "table" then
        for _, ev in ipairs(card.events) do pushEv(ev) end
    end
    table.sort(mergedEvents, function(a, b) return (tonumber(a.at) or 0) > (tonumber(b.at) or 0) end)
    trimEvents(mergedEvents)

    local lessons = {}
    if type(card) == "table" and type(card.lessons) == "table" then
        for k, v in pairs(card.lessons) do lessons[k] = v end
    end
    for k, v in pairs(S.lessons or {}) do lessons[k] = v end

    S.carriers = mergedCarriers
    S.events = mergedEvents
    S.lessons = lessons
    S.hydrated = true
    return S
end

function A.CarrierStandoffOn()
    return A.CARRIER.on ~= false
end

function A.SetCarrierStandoffOn(v)
    local on = (v ~= false and v ~= 0 and v ~= "0" and v ~= "false")
    A.CARRIER.on = on
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", on and "carrier_cfg_1" or "carrier_cfg_0")
    end
    log("setting m_carrierStandoff = " .. tostring(on))
    return true
end

-- Pure deterministic withdrawal skill calculation (DOCTRINE-FIT-1):
-- fighter pilot's own skill (0..100) + carrier captain management command bonus (0..25).
function A.CarrierWithdrawTier(pilotSkill, captainCmd)
    local ps = math.max(0, math.min(100, tonumber(pilotSkill) or 0))
    local cc = math.max(0, math.min(15, tonumber(captainCmd) or 0))
    local cmdBonus = (cc * 100.0 / 15.0) * 0.25
    local score = math.min(100, ps + cmdBonus)
    local tier = 0
    if score >= 80 then
        tier = 3
    elseif score >= 60 then
        tier = 2
    elseif score >= 35 then
        tier = 1
    end
    return tier, score, ps, cmdBonus
end

-- Read player doctrine tenets for standoff distance share, wing return hull %, and pre-jump docking.
-- REA70-ENVELOPE-1 (#208): route UI->MD events via shared 5-cue router.
local function emitUi(ctrl, payload)
    if A and A.EmitUi then return A.EmitUi(ctrl, payload) end
    local add = AddUITriggeredEvent
    if type(add) ~= "function" then return false, "ui bridge unavailable" end
    local c = tostring(ctrl or "")
    if c == "" then return false, "missing control" end
    local t = type(payload)
    if t == "table" then
        local keys = {}
        for rk, v in pairs(payload) do
            if v ~= nil and (type(rk) == "string" or type(rk) == "number") then
                local k = tostring(rk):gsub("^%$", "")
                if k ~= "" then keys[#keys + 1] = { rk = rk, k = k } end
            end
        end
        table.sort(keys, function(a, b) return a.k < b.k end)
        for i = 1, #keys do
            local k = keys[i].k
            local v = payload[keys[i].rk]
            local vt = type(v)
            if vt == "number" then add("aic_rn", k, v)
            elseif vt == "boolean" then add("aic_rb", k, v)
            else add("aic_rk", k); add("aic_rs", vt == "string" and v or tostring(v)) end
        end
    elseif t == "string" then add("aic_rk", ""); add("aic_rs", payload)
    elseif t == "number" then add("aic_rn", "", payload)
    elseif t == "boolean" then add("aic_rb", "", payload)
    end
    local res = add("aic_rgo", c)
    if res == false then return false, "bridge rejected " .. c end
    return true
end

function A.CarrierTenets(docs)
    local list
    if type(A.DocTenets) == "function" then
        list = A.DocTenets("combat", docs)
    elseif not (A.DOC_CFG and A.DOC_CFG.enabled == false) then
        list = (type(docs) == "table") and docs
            or (A._docs and type(A._docs.player) == "table" and A._docs.player)
            or nil
    end
    local share, hull, predock = 70, 50, true
    if type(list) == "table" then
        for _, d in ipairs(list) do
            if type(d) == "table" and tostring(d.t or "") ~= "" then
                local sc = tostring(d.scope or "general"):lower()
                local b = A.DocBranch and A.DocBranch(sc) or sc
                if type(A.DocTenets) == "function" or b == "command" or b == "combat" or b == "defensive" or b == "general" then
                    local low = tostring(d.t):lower()
                    local pctS = low:match("stand%s*off%D*(%d+)%s*%%") or low:match("(%d+)%s*%%%s*radar")
                    if pctS then
                        share = math.max(40, math.min(95, tonumber(pctS) or share))
                    elseif low:find("maximum distance", 1, true) or low:find("stay well back", 1, true) then
                        share = 85
                    elseif low:find("close support", 1, true) then
                        share = 55
                    end

                    local pctH = low:match("(%d+)%s*%%%s*hull") or low:match("recall fighters[^%d]*(%d+)%s*%%") or low:match("return[^%d]*(%d+)%s*%%")
                    if pctH then
                        hull = math.max(15, math.min(80, tonumber(pctH) or hull))
                    elseif low:find("half hull", 1, true) then
                        hull = 50
                    elseif low:find("quarter hull", 1, true) then
                        hull = 25
                    elseif low:find("three quarters", 1, true) then
                        hull = 75
                    end

                    if low:find("no pre%-jump dock") or low:find("skip pre%-jump") then
                        predock = false
                    elseif low:find("wings home before", 1, true) or low:find("dock before", 1, true) or low:find("never jump with fighters", 1, true) then
                        predock = true
                    end
                end
            end
        end
    end
    A.CARRIER.share, A.CARRIER.hull, A.CARRIER.predock = share, hull, predock
    return { share = share, hull = hull, predock = predock }
end

function A.CarrierSyncTenets(docs)
    local t = A.CarrierTenets(docs)
    if AddUITriggeredEvent then
        pcall(emitUi,  "carrier_tenets", {
            share = math.floor(t.share),
            hull = math.floor(t.hull),
            predock = t.predock and 1 or 0,
        })
    end
    return t
end

function A.CarrierSyncCfg()
    if AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", A.CarrierStandoffOn() and "carrier_cfg_1" or "carrier_cfg_0")
    end
    A.CarrierSyncTenets()
    return true
end

-- Opord verb mapping for direct player commands ("hang back", "keep the carrier back", "recall the wings").
function A.CarrierOrderRewrite(orders, userText, ctx)
    if not A.CarrierStandoffOn() or type(orders) ~= "table" then return orders end
    local low = tostring(userText or ""):lower():gsub("%s+", " ")
    local askStandoff = low:find("hang back", 1, true) ~= nil
        or low:find("standoff", 1, true) ~= nil
        or low:find("stand off", 1, true) ~= nil
        or low:find("stay out of the gun", 1, true) ~= nil
        or low:find("out of the gun line", 1, true) ~= nil
        or low:find("keep your distance", 1, true) ~= nil
        or (low:find("keep", 1, true) ~= nil and low:find("back", 1, true) ~= nil and not low:find("bring", 1, true))
    local askRecall = low:find("recall the wing", 1, true) ~= nil
        or low:find("recall all wing", 1, true) ~= nil
        or low:find("recall your wing", 1, true) ~= nil
        or low:find("bring the wings home", 1, true) ~= nil
        or low:find("dock the wings", 1, true) ~= nil
        or low:find("dock all fighters", 1, true) ~= nil
    if not askStandoff and not askRecall then return orders end

    local changed = false
    local out = {}
    for _, st in ipairs(orders) do
        if type(st) == "table" then
            local c = {}
            for k, v in pairs(st) do c[k] = v end
            local vl = tostring(c.verb or ""):lower()
            if askRecall and (vl == "dock" or vl == "return" or vl == "recall") then
                if vl ~= "recall" then changed = true end
                c.verb = "recall"
            elseif askStandoff and (vl == "hold" or vl == "follow" or vl == "patrol" or vl == "withdraw" or vl == "move_to") then
                c.verb = "standoff"
                changed = true
            end
            out[#out + 1] = c
        end
    end
    if changed then
        A.CarrierSyncTenets()
        log("CARRIER opord rewrite matched player phrasing -> mapped verb")
    end
    return out
end

-- Read-only contract getter for Claude's S2 screens (returns defensive copies; available=false pre-hydration).
function A.CarrierView(shipId)
    local S = A._carrier
    local t = A.CarrierTenets()
    if not S or not S.hydrated then
        return {
            available = false,
            on = A.CarrierStandoffOn(),
            tenets = copyTable(t),
            carriers = {},
            events = {},
        }
    end
    if shipId and tostring(shipId) ~= "" then
        local sid = tostring(shipId)
        local row = S.carriers and S.carriers[sid] or nil
        local evs = {}
        for _, ev in ipairs(S.events or {}) do
            if ev.shipid == sid then evs[#evs + 1] = copyTable(ev) end
            if #evs >= 20 then break end
        end
        return {
            available = true,
            on = A.CarrierStandoffOn(),
            tenets = copyTable(t),
            carrier = row and copyTable(row) or nil,
            events = evs,
        }
    end
    return {
        available = true,
        on = A.CarrierStandoffOn(),
        tenets = copyTable(t),
        carriers = copyTable(S.carriers or {}),
        events = copyTable(S.events or {}),
    }
end

function A.CarrierHydrate(cb, force)
    if type(cb) == "boolean" then
        force = cb
        cb = nil
    end
    local S = A._carrier
    if S.loading or (S.hydrated and not force) then
        if S.hydrated and cb then cb(S) end
        return false
    end
    if not A.LoadCard then
        S.hydrated = true
        S.loading = false
        A.CarrierSyncCfg()
        if cb then cb(S) end
        return true
    end
    S.loading = true
    A.LoadCard(TOKEN, function(card)
        A.CarrierMerge(S, card)
        S.loading = false
        if S.dirty then save() end
        A.CarrierSyncCfg()
        if cb then cb(S) end
    end)
    return true
end

-- Top-level event handler with ZERO nested function definitions (voicecensus scanning span rule).
function A.CarrierOnEvent(param)
    if not A.CarrierStandoffOn() then return false end
    local p = parsePipe(param)
    local op = tostring(p.op or "")
    if op == "" then return false end

    local S = A._carrier
    local shipId = tostring(p.shipid or "")
    local shipName = (tostring(p.ship or "") ~= "") and tostring(p.ship) or shipId
    local captName = (tostring(p.capt or "") ~= "") and tostring(p.capt) or "Commander"
    local captSeed = tostring(p.seed or "")
    local secName = tostring(p.sector or "")
    local atSec = math.floor(tonumber(p.t) or nowSec())
    local wingId = tostring(p.wingid or "")
    local wingName = (tostring(p.wing or "") ~= "") and tostring(p.wing) or wingId

    if shipId ~= "" then
        local cur = S.carriers[shipId] or { ship = shipName, shipid = shipId, capt = captName, rtb = 0, losses = 0, clean = 0 }
        cur.ship = shipName
        cur.capt = captName
        cur.seed = captSeed
        cur.at = atSec
        cur.sector = secName
        if op == "standoff_on" then
            cur.mode = "standoff"
            cur.share = tonumber(p.share) or cur.share
            cur.hull = tonumber(p.hull) or cur.hull
            cur.trader = (tonumber(p.trader) == 1)
        elseif op == "recall_on" then
            cur.mode = "recall"
            cur.wings = tonumber(p.wings) or cur.wings
        elseif op == "wing_rtb" or op == "no_shiptrader" then
            cur.rtb = (tonumber(cur.rtb) or 0) + 1
            cur.trader = (op == "wing_rtb")
        elseif op == "wing_lost" then
            cur.losses = math.max(tonumber(p.losses) or 0, (tonumber(cur.losses) or 0) + 1)
        elseif op == "sortie_clean" then
            cur.clean = (tonumber(cur.clean) or 0) + 1
        end
        S.carriers[shipId] = cur
    end

    local ev = {
        op = op,
        at = atSec,
        ship = shipName,
        shipid = shipId,
        capt = captName,
        wing = wingName,
        wingid = wingId,
        tier = tonumber(p.tier),
        hull = tonumber(p.hull),
        losses = tonumber(p.losses),
        left = tonumber(p.left),
        rtb = tonumber(p.rtb),
        sector = secName,
        atk = tostring(p.atk or ""),
    }
    table.insert(S.events, 1, ev)
    trimEvents(S.events)

    local token = (captSeed ~= "") and ("npc" .. captSeed:gsub("%-", "m")) or ""
    if op == "sortie_clean" and token ~= "" and A.HonoursRecord and A.HonoursAward then
        if type(A._honours) ~= "table" and A.HonoursEnsure then pcall(A.HonoursEnsure) end
        local rec = A.HonoursRecord(token)
        if rec then
            local rtbN = math.floor(tonumber(p.rtb) or 1)
            local cite = "brought " .. tostring(rtbN) .. " hurt wing craft home aboard the " .. shipName .. " without loss"
            A.HonoursAward(rec, "achievement", "carrier:ach:" .. shipId .. ":" .. tostring(atSec), cite, A.GameDay and A.GameDay() or 0, { ctx = { sec = secName, ship = shipName } })
            if A.HonoursSave then pcall(A.HonoursSave) end
        end
    end

    if op == "wing_lost" and (tonumber(p.losses) or 0) >= 2 and A.DocRecAdd then
        local lKey = shipId .. ":" .. tostring(math.floor(atSec / 3600))
        if not S.lessons[lKey] then
            S.lessons[lKey] = true
            pcall(A.DocRecAdd, {
                change = "add",
                text = "combat: recall fighters earlier under heavy losses",
                because = shipName .. " lost " .. tostring(math.floor(tonumber(p.losses) or 2)) .. " wing craft during action",
            }, captName)
        end
    end

    S.dirty = true
    if not S.hydrated and not S.loading then
        A.CarrierHydrate()
    end
    save()

    local titleStr, bodyStr, briefStr, prio
    if op == "under_fire" then
        local atkName = (tostring(p.atk or "") ~= "") and tostring(p.atk) or "heavy fire"
        local fbName = tostring(p.fb or "")
        titleStr = "Carrier under fire: " .. shipName
        bodyStr = shipName .. " is taking fire from " .. atkName .. " in " .. (secName ~= "" and secName or "sector")
            .. "; fighters scrambled and falling back" .. (fbName ~= "" and (" beside " .. fbName) or "") .. "."
        briefStr = "Report concisely that the carrier is under heavy fire, has scrambled her wings, and is falling back."
        prio = "high"
    elseif op == "no_shiptrader" then
        titleStr = "Repair bay unavailable: " .. shipName
        bodyStr = wingName .. " broke off for " .. shipName .. " (hull " .. tostring(math.floor(tonumber(p.hull) or 0))
            .. "%), but the carrier lacks a ship trader so she docked to hold instead."
        briefStr = "Report honestly that a damaged wing fighter returned to the carrier and docked because no ship trader is aboard to repair her."
        prio = "normal"
    elseif op == "wing_lost" then
        titleStr = "Wing lost: " .. wingName
        bodyStr = wingName .. " of " .. shipName .. " was destroyed" .. (secName ~= "" and (" in " .. secName) or "") .. "."
        briefStr = "Report in one solemn line that a wing fighter from the carrier was destroyed in action."
        prio = "normal"
    elseif op == "wings_abandoned" then
        local nLeft = math.floor(tonumber(p.left) or 1)
        titleStr = "Wings left behind: " .. shipName
        bodyStr = shipName .. " jumped into " .. (secName ~= "" and secName or "sector") .. " with " .. tostring(nLeft)
            .. " recoverable wing craft still undocked behind her."
        briefStr = "Report briskly that the carrier left undocked wing craft behind when jumping sectors."
        prio = "high"
    elseif op == "sortie_clean" then
        local rtbN = math.floor(tonumber(p.rtb) or 1)
        titleStr = "Clean carrier recovery: " .. shipName
        bodyStr = captName .. " brought " .. tostring(rtbN) .. " damaged wing craft safely back aboard " .. shipName .. " with zero losses."
        briefStr = "Report briefly that the carrier captain recovered every damaged wing fighter safely without loss."
        prio = "low"
    else
        return true
    end

    if A.Voice then
        A.Voice({
            family = "carrier",
            speaker = { name = captName, role = "officer", faction = "player" },
            facts = { ship = shipName, capt = captName, wing = wingName, sector = secName, op = op },
            brief = briefStr,
            plain = { title = titleStr, body = bodyStr, sender = captName },
            record = titleStr,
            sender = captName,
            priority = prio,
            key = "carr:" .. op .. ":" .. shipId .. ":" .. tostring(atSec) .. ":" .. wingId,
        })
    elseif AddUITriggeredEvent then
        emitUi( "comms_incoming", {
            title = titleStr,
            body = bodyStr,
            sender = captName,
            priority = prio,
        })
    end
    return true
end

if RegisterEvent then
    RegisterEvent("AIChat.carrier_event", function(_, param)
        A.CarrierOnEvent(param)
    end)
    RegisterEvent("AIChat.toggles_config", function()
        if not (A._carrier.hydrated or A._carrier.loading) then
            A.CarrierHydrate()
        end
        A.CarrierSyncCfg()
    end)
    RegisterEvent("AIChat.open", function()
        A.CarrierSyncCfg()
    end)
    RegisterEvent("AIChat.backend_config", function()
        A.CarrierSyncCfg()
    end)
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.CarrierHydrate) end

if DebugError then DebugError("[AICHAT][CARRIER] aic_carrier.lua loaded") end
