-- aic_envoy.lua - ENVOYS BETWEEN REALMS (#828, SPEC-828 P1, GH #53)
--
-- Ken 2026-10-25: AI factions follow the comms rule too - "this will lead to information as a resource, you can intercept a
-- messenger and coerce them into giving it up". With comms range on, a council's proposal to another realm (ultimatum, peace,
-- reparations, alliance, protection) no longer lands at once: one of its own ships carries it (md Strat_envoy), and the other
-- council weighs it only when the envoy has arrived. Realms whose stations share a sector are within each other's comms and
-- answer at once. An envoy lost on the way means the proposal never arrived - nothing is invented. The envoy's pilot knows what
-- he carries (#714 ledger): a messenger worth intercepting.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][ENVOY] " .. tostring(m)) end end

A.ENVOY = { KINDS = { ultimatum = true, seek_peace = true, demand_reparations = true, offer_alliance = true, offer_protection = true, propose_accord = true, sign_accord = true, refuse_accord = true, give_notice = true } } -- CODEX ACCORDS A1

-- pure: does this council decision travel by envoy?
function A.EnvoyNeeded(fac, d, mode)
    mode = tonumber(mode or A.RANGE_MODE) or 0
    if mode < 1 or type(d) ~= "table" or not A.ENVOY.KINDS[tostring(d.kind)] then return false end
    local t = tostring(d.target or "none")
    return t ~= "none" and t ~= "player" and t ~= tostring(fac)
end

local function now() return (GetCurTime and GetCurTime()) or 0 end
local function saveStrat()
    local fn = A._stratSave or A.StratSaveSt
    if fn then pcall(fn) end
end

-- live: the decision is recorded, MD finds the envoy; the target is pressed only when it arrives -> true (deferred)
function A.EnvoySend(s, fac, d, eng)
    s.envoys = s.envoys or {}
    local id = tostring(fac) .. "_" .. tostring(d.target) .. "_" .. tostring(d.kind) .. "_" .. math.floor(now())
    s.envoys[id] = { fac = fac, target = d.target, kind = d.kind, statement = tostring(d.statement or ""):sub(1, 200), eng = eng, t = now() }
    saveStrat()
    pcall(function() AddUITriggeredEvent("ai_influence", "strat_envoy", { id = id, fac = tostring(fac), target = tostring(d.target),
        kind = tostring(d.kind) }) end)
    log("SENT? " .. id .. " - " .. tostring(fac) .. " sends word to " .. tostring(d.target) .. " (" .. tostring(d.kind) .. ")")
    return true
end

-- #850 (GH #53) the terms ride WITH the envoy. pure: attach them to the newest envoy of this sitting (same realm, target, move)
-- that carries none yet -> true when held. They take effect on delivery (strat_apply, or the protection registry).
function A.EnvoyHold(s, fac, d, terms)
    local best, bt
    for id, e in pairs((s and s.envoys) or {}) do
        if e.fac == fac and tostring(e.target) == tostring(d.target) and e.kind == d.kind and e.terms == nil then
            local t = tonumber(e.t) or 0
            if not best or t > bt then best, bt = id, t end
        end
    end
    if not best then return false end
    s.envoys[best].terms = terms
    return true
end

-- pure: the standing-offer book a move is recorded in (aic_strategy council: s.ult / s.peace / s.alliance) -> "book|fac|target"
local PEND_BOOK = { ultimatum = "ult", seek_peace = "peace", demand_reparations = "peace", offer_alliance = "alliance", propose_accord = "accord" } -- CODEX ACCORDS A1
function A.EnvoyPendKey(fac, kind, target)
    local b = PEND_BOOK[tostring(kind)]
    return b and (b .. "|" .. tostring(fac) .. "|" .. tostring(target)) or nil
end
-- pure: the envoy's journey ended - delivered: the offer stands (answerable); lost: it is withdrawn, as if never made
function A.EnvoyUnpend(s, e, delivered)
    local pk = A.EnvoyPendKey(e and e.fac, e and e.kind, e and e.target)
    if not (pk and s and s.pend and s.pend[pk]) then return false end
    if e.kind=="propose_accord" and not (A.TreatyEnvoyOwns and A.TreatyEnvoyOwns(s,e)) then return false end -- CODEX ACCORDS A1: stale envelope never clears a new offer
    s.pend[pk] = nil
    if not delivered then
        local b = PEND_BOOK[tostring(e.kind)]
        if s[b] and s[b][e.fac] then s[b][e.fac][e.target] = nil end
        -- #898 fix pass (laws review #5): an ultimatum never given gives its dated reasons back (chain w undone, its reasons dropped)
        if tostring(e.kind) == "ultimatum" and A.HarmsUltLost then pcall(A.HarmsUltLost, e.fac, e.target) end
    end
    return true
end

-- the word arrived: its terms take effect now (the same calls the council made before envoys)
function A.EnvoyDeliverTerms(s, e)
    local t = type(e) == "table" and e.terms
    if type(t) ~= "table" then return false end
    if t.treaty then -- CODEX ACCORDS A1: typed result, never the free-form strat_apply path
        return A.TreatyDeliver and A.TreatyDeliver(s,e) or false
    elseif t.assoc then
        if A.AssocApply then pcall(A.AssocApply, e.fac, { kind = e.kind, target = e.target, statement = e.statement }, nil, s) end
    elseif t.econ then
        if A.EconDeliver then pcall(A.EconDeliver, s, e, t) end   -- #890 a warning stands from the moment it arrives (aic_econ.lua)
    elseif AddUITriggeredEvent then
        pcall(function() AddUITriggeredEvent("ai_influence", "strat_apply", t) end)
    end
    return true
end

-- pure: apply a delivered proposal to the state the council reads (the same pressure and reason it got before envoys)
function A.EnvoyApply(s, e, via, fname)
    fname = fname or tostring
    local t = tostring(e and e.target or "")
    s.pressure, s.why = s.pressure or {}, s.why or {}
    local cap = tonumber(A.STRAT_PRESSURE_MAX) or 100
    local hasRoster = (type(A._strat) == "table" and next(A._strat) ~= nil) or (type(s.prev) == "table" and next(s.prev) ~= nil)
    local function seatedOf(f)
        return (type(A._strat) == "table" and A._strat[f]) or (type(s.prev) == "table" and s.prev[f])
    end
    local canPress = t ~= "" and t ~= "none" and t ~= "player" and (not hasRoster or seatedOf(t) ~= nil)
    -- CODEX COUNCIL REASONS: delivered terms and pressure have distinct witnesses.
    -- UI-05 (#98 INF-04 / #76): only a seated realm is pressed when a council roster exists, and never past 100.
    if canPress and (tonumber(e.eng) or 0) > 0 then
        local reason = fname(e.fac) .. " - " .. tostring(e.kind):gsub("_", " ") .. ": \"" .. tostring(e.statement):sub(1, 120) .. "\""
            .. (via and via ~= "" and (" (brought by " .. via .. ")") or "")
        if A.StratWhyAdd and A.StratWhyAdd(s, t, reason) then
            s.pressure[t] = math.min(cap, (s.pressure[t] or 0) + e.eng)
        else log("ENVOY pressure held for " .. tostring(t) .. " - reason owner unavailable or full") end
    end
    -- END CODEX COUNCIL REASONS
    -- #610 the threat ripples to the target's allies - when the ultimatum is known, i.e. now
    local rip = {}
    local picT = seatedOf(t)
    if e.kind == "ultimatum" and picT then
        for _, al in ipairs(picT.allies or {}) do
            if al ~= e.fac and al ~= "none" and al ~= "player" and seatedOf(al) then
                -- CODEX COUNCIL REASONS: a refused reason is not an applied ripple.
                if A.StratWhyAdd and A.StratWhyAdd(s, al, "our ally " .. fname(t) .. " was given an ultimatum by " .. fname(e.fac)) then
                    s.pressure[al] = math.min(cap, (s.pressure[al] or 0) + 20)
                    rip[#rip + 1] = al
                else log("ENVOY pressure held for " .. tostring(al) .. " - reason owner unavailable or full") end
                -- END CODEX COUNCIL REASONS
            end
        end
    end
    return rip
end

if RegisterEvent then
    RegisterEvent("AIChat.strat_envoy", function(_, param)
        local p = {}
        for pair in tostring(param or ""):gmatch("([^|]+)") do
            local eq = pair:find("=", 1, true)
            if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
        end
        local s = A._stratSt
        local e = type(s) == "table" and s.envoys and s.envoys[p.id]
        if not e then return end
        if p.kind == "sent" then
            log("ENVOY " .. tostring(p.ship) .. " (" .. tostring(p.pilot) .. ") of " .. e.fac .. " carries the " .. e.kind .. " to " .. e.target
                .. " - bound for " .. tostring(p.dest) .. " in " .. tostring(p.sector))
            local seed = tostring(p.oseed or "")
            if seed ~= "" and A.KnowMint then
                A.KnowMint("envoy:" .. p.id, (A._stratFname and A._stratFname(e.fac) or e.fac) .. "'s " .. e.kind:gsub("_", " ") .. " to "
                    .. (A._stratFname and A._stratFname(e.target) or e.target) .. ": " .. e.statement, "strategic",
                    { "npc" .. seed:gsub("%-", "m") }, "carried", nil, e.fac)   -- #883 the envoy's faction's secret, not the player's
            end
            return
        end
        s.envoys[p.id] = nil
        -- CODEX ACCORDS A1: a delayed old envelope cannot press a council or alter a newer offer.
        local treaty=type(e.terms)=="table" and e.terms.treaty
        if treaty and not (A.TreatyEnvoyCurrent and A.TreatyEnvoyCurrent(s,e)) then
            log("STALE ACCORD WORD "..p.id.." - no terms, pressure or new pending offer changed")
            saveStrat()
            return
        end
        local arrived=p.kind=="delivered" or p.kind=="overlap"
        local accordBar=arrived and A.TreatyHostileReason and A.TreatyHostileReason(e.fac,e.kind,e.target)
        if accordBar then
            A.EnvoyUnpend(s,e,false)
            if type(e.terms)=="table" and e.terms.econ and A.EconLost then pcall(A.EconLost,s,e) end
            log("WORD HELD "..p.id.." - "..accordBar)
        elseif treaty and arrived then
            local took=A.EnvoyDeliverTerms(s,e)
            if took then
                A.EnvoyApply(s,e,p.kind=="overlap" and "" or tostring(p.ship or "an envoy"),A._stratFname)
                A.EnvoyUnpend(s,e,true)
                log("ACCORD WORD ARRIVED "..p.id.." - "..(e.kind=="give_notice" and "notice awaits confirmation" or "signing still requires its confirmed outcome"))
            else
                A.EnvoyUnpend(s,e,false)
                if A.TreatyEnvoyLost then A.TreatyEnvoyLost(s,e) end
                log("ACCORD WORD HELD "..p.id.." - no terms applied")
            end
        elseif p.kind == "delivered" or p.kind == "overlap" then
            local rip = A.EnvoyApply(s, e, p.kind == "overlap" and "" or tostring(p.ship or "an envoy"), A._stratFname)
            local took = A.EnvoyDeliverTerms(s, e)   -- #850 the terms take effect now, not when the council decided
            A.EnvoyUnpend(s, e, true)                -- #850 and the offer can be answered from now on
            log("DELIVERED " .. p.id .. (p.kind == "overlap" and " - their stations share a sector: within comms at once" or (" by " .. tostring(p.ship)))
                .. (#rip > 0 and (" - allies pressed: " .. table.concat(rip, ", ")) or "") .. (took and " - its terms take effect" or ""))
        else
            A.EnvoyUnpend(s, e, false)   -- #850 an offer that never arrived is withdrawn
            if treaty and A.TreatyEnvoyLost then A.TreatyEnvoyLost(s,e) end -- CODEX ACCORDS A1
            if type(e.terms) == "table" and e.terms.econ and A.EconLost then pcall(A.EconLost, s, e) end   -- #890 a warning never given
            log("NEVER ARRIVED " .. p.id .. " - " .. tostring(p.why or p.kind) .. " (the " .. e.target .. " council never hears of it"
                .. (e.terms and "; its terms never take effect)" or ")"))
        end
        saveStrat()
    end)
end
log("aic_envoy.lua loaded")
