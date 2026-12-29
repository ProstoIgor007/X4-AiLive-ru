-- aic_artofwar.lua - SPEC-ARTOFWAR-1 S2 (#174):
-- Shared five-factor pre-war assessment (Ch. 1 Laying Plans: Way, Heaven, Earth, Command, Method) computed
-- deterministically from real engine facts (_strat, WarLedger, SectorRoles, FactionConstitution, officer skill,
-- CoalitionThreatMatrix). Consumed by strategy councils (council.artofwar), officer SITREPs (SaSitrep),
-- player war briefings (ArtOfWarWarBriefing), and E5 OPORD Paragraph 1 + Stage-1 doctrine weights.
--
-- Keeps: zero LLM calls, strict fog of war (unobserved realms stay unknown), zero invented book quotes pending S0,
-- m_sunTzu OFF disables Sun Tzu framing while five-factor engine truth continues running cleanly.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][ARTOFWAR] " .. tostring(m)) end
end

A.ARTOFWAR_V = 1
A.ARTOFWAR = A.ARTOFWAR or { officers = true, councilPrompt = true }

A.ARTOFWAR_WEIGHTS = {
    way = 0.22,
    heaven = 0.18,
    earth = 0.20,
    command = 0.20,
    method = 0.20,
}

local WAR_MOVES = {
    declare_war = true,
    ultimatum = true,
    reinforce_front = true,
    launch_offensive = true,
    seek_peace = true,
    accept_peace = true,
    protect_sector = true,
    break_alliance = true,
}

local function clamp(v, lo, hi)
    v = tonumber(v) or 0
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function trim(s)
    return tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function low(s)
    return trim(s):lower()
end

local function facLabel(fid)
    local f = low(fid)
    if f == "" or f == "none" or f == "self" then return "the realm" end
    if f == "player" then return "your forces" end
    if type(A.FacDisplay) == "function" then
        local ok, s = pcall(A.FacDisplay, nil, f, "a neighbouring realm")
        if ok and type(s) == "string" and s ~= "" and s ~= f then return s end
    end
    if type(A.FactionName) == "function" then
        local ok, s = pcall(A.FactionName, f)
        if ok and type(s) == "string" and s ~= "" and s ~= f then return s end
    end
    return "a neighbouring realm"
end

local function bandOf(score)
    if score >= 0.70 then return "strong" end
    if score >= 0.45 then return "steady" end
    if score >= 0.25 then return "strained" end
    return "critical"
end

-- ---------------------------------------------------------------- settings

function A.ArtOfWarOfficersEnabled()
    return not (A.ARTOFWAR and A.ARTOFWAR.officers == false)
end

function A.ArtOfWarSetOfficers(v)
    A.ARTOFWAR = A.ARTOFWAR or {}
    A.ARTOFWAR.officers = (v == true)
    return true
end

-- ---------------------------------------------------------------- engine-truth data readers

local function gameNow()
    if type(A.GameSeconds) == "function" then
        local ok, t = pcall(A.GameSeconds)
        if ok and tonumber(t) and tonumber(t) > 0 then return math.floor(tonumber(t)) end
    end
    if GetCurTime then
        local ok, t = pcall(GetCurTime)
        if ok and tonumber(t) and tonumber(t) > 0 then return math.floor(tonumber(t)) end
    end
    return 0
end

local function sideLossValue(side)
    if type(side) ~= "table" then return 0 end
    local score = tonumber(side.score) or 0
    local count = (tonumber(side.mil) or 0) + (tonumber(side.civ) or 0) * 0.5 + (tonumber(side.stations) or 0) * 6
    return math.max(score, count)
end

local function ledgerRowParties(row)
    if type(row) ~= "table" then return "", "", nil, nil end
    if type(row.facA) == "string" or type(row.facB) == "string" then
        return low(row.facA), low(row.facB), row.a, row.b
    end
    if type(row.aFac) == "string" or type(row.bFac) == "string" then
        return low(row.aFac), low(row.bFac), row.a, row.b
    end
    if type(row.a) == "string" or type(row.b) == "string" then
        return low(row.a), low(row.b), row.aLoss, row.bLoss
    end
    return "", "", nil, nil
end

local function gatherWarStats(fid, pic, opts)
    local wars = type(opts.wars) == "table" and opts.wars or (type(pic.wars) == "table" and pic.wars or {})
    local warCount = #wars
    local maxHours = 0
    local myLosses = 0
    local maxEnemyFc = 0

    for _, w in ipairs(wars) do
        if type(w) == "table" then
            maxHours = math.max(maxHours, tonumber(w.hours) or tonumber(w.tracked) or 0)
            myLosses = myLosses + (tonumber(w.myLoss) or 0)
            maxEnemyFc = math.max(maxEnemyFc, tonumber(w.theirFc) or 0)
        end
    end

    local all = type(opts.warLedgers) == "table" and opts.warLedgers or nil
    if not all and type(A.WarLedgers) == "function" then
        local ok, res = pcall(A.WarLedgers)
        if ok and type(res) == "table" then all = res end
    end
    if type(all) == "table" then
        local ledgerWars = 0
        local ledgerLosses = 0
        local now = tonumber(opts.now) or gameNow()
        for _, row in ipairs(all) do
            if type(row) == "table" and (not row.closed or row.closed == false) then
                local a, b, sideA, sideB = ledgerRowParties(row)
                if a == fid or b == fid then
                    ledgerWars = ledgerWars + 1
                    local mySide = (a == fid) and sideA or sideB
                    ledgerLosses = ledgerLosses + sideLossValue(mySide)
                    local since = tonumber(row.since)
                    if since and since > 0 and now > since then
                        maxHours = math.max(maxHours, (now - since) / 3600)
                    end
                end
            end
        end
        warCount = math.max(warCount, ledgerWars)
        myLosses = math.max(myLosses, ledgerLosses)
    end

    return warCount, maxHours, myLosses, maxEnemyFc
end

local function gatherFrontsCount(fid, opts)
    if tonumber(opts.fronts) then return tonumber(opts.fronts) end
    local list = (A._fronts and A._fronts.list) or {}
    local n = 0
    for _, fr in ipairs(list) do
        if type(fr) == "table" and (low(fr.a) == fid or low(fr.b) == fid) then
            n = n + 1
        end
    end
    return n
end

local function gatherSectorStress(fid, opts)
    local total, stressed = 0, 0
    local info = type(opts.sectorRoles) == "table" and opts.sectorRoles or nil
    if not info and type(A.SectorRoles) == "function" then
        local ok, res = pcall(A.SectorRoles, fid)
        if ok and type(res) == "table" then info = res end
    end
    if type(info) == "table" then
        if info.available == false then return 0, 0 end
        if type(info.contested) == "table" or type(info.critical) == "table"
            or type(info.border) == "table" or type(info.core) == "table" then
            local contested = type(info.contested) == "table" and info.contested or {}
            local border = type(info.border) == "table" and info.border or {}
            local critical = type(info.critical) == "table" and info.critical or {}
            local core = type(info.core) == "table" and info.core or {}
            total = #contested + #border + #critical + #core
            stressed = #contested + (#border * 0.5)
            -- CLAUDE (Gemini offline) #174 build 971: SectorRoles buckets hold entry tables that already carry contested/border
            -- (aic_sector_roles cloneEntry); a bare name is looked up through SectorRoleInfo
            for _, entry in ipairs(critical) do
                local rec = entry
                if type(entry) ~= "table" and type(A.SectorRoleInfo) == "function" then
                    local okR, r = pcall(A.SectorRoleInfo, fid, entry)
                    rec = okR and r or nil
                end
                do
                    if type(rec) == "table" then
                        if rec.contested then
                            stressed = stressed + 1
                        elseif rec.border then
                            stressed = stressed + 0.5
                        end
                    end
                end
            end
        else
            for _, sec in ipairs(info) do
                if type(sec) == "table" then
                    total = total + 1
                    local role = low(sec.role)
                    if role == "contested" or (role == "critical" and sec.contested) then
                        stressed = stressed + 1
                    elseif role == "border" or (role == "critical" and sec.border) then
                        stressed = stressed + 0.5
                    end
                end
            end
        end
    end
    return total, stressed
end

local function gatherCoalitionStats(fid, opts)
    if tonumber(opts.coalitionThreat) then
        return clamp(opts.coalitionThreat, 0, 1), false
    end
    local idx = type(opts.coalitionIndex) == "table" and opts.coalitionIndex or nil
    if not idx then
        local idxFn = rawget(A, "CoalitionPowerIndex")
        if type(idxFn) == "function" then
            local okI, res = pcall(idxFn)
            if okI and type(res) == "table" then idx = res end
        end
    end
    if type(idx) ~= "table" or not idx.available then return 0, false end
    local row = idx.byFac and idx.byFac[fid]
    if type(row) ~= "table" then return 0, false end
    local rowKnown = (fid == "player") or (row.known == true)
    if row.eligibleTarget == false then return 0, rowKnown end
    local share = math.max(
        tonumber(row.milShare) or 0,
        tonumber(row.powerShare) or 0,
        tonumber(row.share) or 0
    )
    local preset = type(idx.preset) == "table" and idx.preset or nil
    local thresh = math.min(
        tonumber(preset and preset.alarmMilShare) or 0.35,
        tonumber(preset and preset.alarmPowerShare) or 0.35
    )
    if row.alarming == true or share >= thresh then
        local floor = math.max(0, thresh - 0.10)
        return clamp((share - floor) * 1.5, 0, 1), rowKnown
    end
    return 0, rowKnown
end

local function constitutionFactor(fid)
    if type(A.FactionConstitution) ~= "function" then return 0 end
    local ok, c = pcall(A.FactionConstitution, fid)
    if not ok or type(c) ~= "table" then return 0 end
    if c.binds == "now" then return 0.12 end
    return 0.04
end

-- ---------------------------------------------------------------- Core: Five Factors (Laying Plans)

function A.ArtOfWarFiveFactors(fid, pic, opts)
    opts = type(opts) == "table" and opts or {}
    fid = low(fid)
    if type(pic) ~= "table" then
        -- build 1023 (#174 review P2, fog of war): A._strat is the galaxy census - each realm's OWN picture, engine truth. A read
        -- of a FOREIGN realm (an officer's SITREP, the player's war briefing) never falls back to it; it sees only what is on the
        -- public record (war ledgers, fronts, sector roles, known coalition rows) or what the caller passes in.
        pic = (not opts.foreign and A._strat and A._strat[fid]) or {}
    end

    local warCount, maxHours, myLosses, maxEnemyFc = gatherWarStats(fid, pic, opts)
    local frontCount = gatherFrontsCount(fid, opts)
    local srTotal, srStressed = gatherSectorStress(fid, opts)
    local coalThreat, coalKnown = gatherCoalitionStats(fid, opts)

    local hasStrat = (pic.fc ~= nil or pic.sec ~= nil or pic.stations ~= nil or #(pic.wars or {}) > 0)
    local observed = hasStrat or (warCount > 0) or (frontCount > 0) or (srTotal > 0) or coalKnown or (tonumber(opts.skill) ~= nil)

    if not observed then
        return {
            faction = fid,
            observed = false,
            way = 0.50,
            heaven = 0.50,
            earth = 0.50,
            command = 0.50,
            method = 0.50,
            overall = 0.50,
            verdict = "unobserved",
            posture = "recon",
            strongest = "none",
            weakest = "none",
            factors = {},
            summary = "Dispositions for " .. facLabel(fid) .. " are unobserved; gather reconnaissance before judging strength.",
            source = "art_of_war",
        }
    end

    local stratP = 0
    if A._stratSt and type(A._stratSt.pressure) == "table" then
        stratP = clamp((tonumber(A._stratSt.pressure[fid]) or 0) / 100.0, 0, 1)
    end
    local ltot = tonumber(pic.ltot) or 0
    local fc = tonumber(pic.fc)
    local secCount = math.max(1, tonumber(pic.sec) or (srTotal > 0 and srTotal or 1))
    local yards = tonumber(pic.yards) or 0
    local wharfs = tonumber(pic.wharfs) or 0
    local stations = math.max(1, tonumber(pic.stations) or 1)
    local shorts = tonumber(pic.short) or 0
    local fstCount = 0
    if type(pic.fst) == "table" then
        for _, n in pairs(pic.fst) do fstCount = fstCount + (tonumber(n) or 0) end
    end

    -- 1. Way (morale, unity, war exhaustion)
    local strain = math.max(stratP, clamp((myLosses + ltot * 0.25) / math.max(12, (fc or 12) * 0.8), 0, 1))
    local way = clamp(0.90 - strain * 0.65 - math.min(warCount, 3) * 0.06, 0.08, 0.98)

    -- 2. Heaven (timing, prolonged war drag, rising coalition alarm)
    local durDrag = clamp(maxHours / 96.0, 0, 1)
    local heaven = clamp(0.88 - durDrag * 0.48 - coalThreat * 0.25 - math.min(warCount, 3) * 0.05, 0.10, 0.98)

    -- 3. Earth (contested terrain, border pressure, foreign stations inside territory)
    local roleRatio = (srTotal > 0) and (srStressed / srTotal) or 0
    local frontRatio = clamp(frontCount / secCount, 0, 1)
    local foreignRatio = clamp(fstCount / math.max(1, secCount * 2), 0, 1)
    local earth = clamp(0.88 - roleRatio * 0.35 - frontRatio * 0.35 - foreignRatio * 0.20, 0.10, 0.98)

    -- 4. Command (leadership readiness, force ratio vs enemy, constitutional decisiveness or officer skill)
    local cmdBase
    if tonumber(opts.skill) then
        cmdBase = clamp(0.25 + clamp(tonumber(opts.skill), 0, 5) * 0.14, 0.15, 0.95)
    else
        local fleetScore = clamp((fc or 12) / 36.0, 0.15, 0.85)
        local ratioAdj = 0
        if maxEnemyFc > 0 and fc ~= nil then
            ratioAdj = clamp((fc - maxEnemyFc) / math.max(20, maxEnemyFc) * 0.20, -0.25, 0.15)
        end
        cmdBase = fleetScore + ratioAdj + constitutionFactor(fid)
    end
    if not opts.foreign and tonumber(opts.skill) == nil and A._stratSt and type(A._stratSt.offShort) == "table" and type(A._stratSt.offShort[fid]) == "table" then
        local shRec = A._stratSt.offShort[fid]
        local shNow = tonumber(opts.now) or gameNow()
        if (tonumber(shRec.t) or 0) > 0 and (shNow <= 0 or (shNow - tonumber(shRec.t)) < 6 * 3600) then
            cmdBase = cmdBase - 0.12
        end
    end
    local command = clamp(cmdBase, 0.10, 0.98)

    -- 5. Method (logistics, shipyard/wharf capacity, station supply shortages)
    local hasProduction = (pic.yards ~= nil or pic.wharfs ~= nil)
    local prodScore = hasProduction and (((yards + wharfs) > 0) and 0.82 or 0.30) or 0.72
    local shortRatio = clamp(shorts / stations, 0, 1)
    local method = clamp(prodScore - shortRatio * 0.45, 0.08, 0.98)

    local W = A.ARTOFWAR_WEIGHTS
    local overall = clamp(
        W.way * way + W.heaven * heaven + W.earth * earth + W.command * command + W.method * method,
        0.05, 0.98)

    local verdict = "contested"
    local posture = "balanced"
    if overall >= 0.65 and way >= 0.45 and method >= 0.45 then
        verdict = "favorable"
        posture = "offensive"
    elseif overall < 0.28 or (way < 0.25 and method < 0.30) then
        verdict = "unwinnable"
        posture = "seek_terms"
    elseif overall < 0.45 or method < 0.30 or way < 0.30 then
        verdict = "unfavorable"
        posture = "defensive"
    end

    local scores = {
        { k = "way", label = "Way", v = way, b = bandOf(way) },
        { k = "heaven", label = "Heaven", v = heaven, b = bandOf(heaven) },
        { k = "earth", label = "Earth", v = earth, b = bandOf(earth) },
        { k = "command", label = "Command", v = command, b = bandOf(command) },
        { k = "method", label = "Method", v = method, b = bandOf(method) },
    }
    local best, worst = scores[1], scores[1]
    for i = 2, #scores do
        if scores[i].v > best.v then best = scores[i] end
        if scores[i].v < worst.v then worst = scores[i] end
    end

    local factors = {
        way = { score = way, band = bandOf(way), note = "cohesion and battle strain" },
        heaven = { score = heaven, band = bandOf(heaven), note = "war duration and strategic timing" },
        earth = { score = earth, band = bandOf(earth), note = "borders and contested terrain" },
        command = { score = command, band = bandOf(command), note = "fleet strength and command control" },
        method = { score = method, band = bandOf(method), note = "yards and supply readiness" },
    }

    local summary = string.format(
        "Way %.2f (%s), Heaven %.2f (%s), Earth %.2f (%s), Command %.2f (%s), Method %.2f (%s) -> %s (%s)",
        way, factors.way.band,
        heaven, factors.heaven.band,
        earth, factors.earth.band,
        command, factors.command.band,
        method, factors.method.band,
        verdict, posture)

    return {
        faction = fid,
        observed = true,
        way = way,
        heaven = heaven,
        earth = earth,
        command = command,
        method = method,
        overall = overall,
        verdict = verdict,
        posture = posture,
        strongest = best.k,
        weakest = worst.k,
        factors = factors,
        summary = summary,
        source = "art_of_war",
    }
end

-- ---------------------------------------------------------------- Doctrine Weights Consumer (#174 -> #6/#175)

function A.ArtOfWarDoctrineWeights(fid, pic, opts)
    local base = A.INF_WEIGHTS or {
        military_pressure = 0.30, economic_pressure = 0.20, recent_losses = 0.15,
        logistics_stress = 0.10, hidden_affinity = 0.10, salient_memory = 0.10,
        player_alignment = 0.05, cooldown = 0.40,
    }
    local out = {}
    for k, v in pairs(base) do out[k] = v end

    local ff = A.ArtOfWarFiveFactors(fid, pic, opts)
    if not ff.observed then return out end

    -- Ch. 2 / Ch. 7: strained logistics or prolonged war elevate supply & losses sensitivity
    if ff.method < 0.45 or ff.heaven < 0.45 then
        out.logistics_stress = out.logistics_stress + 0.10
        out.economic_pressure = out.economic_pressure + 0.06
        out.recent_losses = out.recent_losses + 0.06
        out.hidden_affinity = out.hidden_affinity - 0.04
    end
    -- Ch. 4: unfavorable position favors defensive prudence over emotional escalation
    if ff.verdict == "unfavorable" or ff.verdict == "unwinnable" or ff.earth < 0.45 then
        out.military_pressure = out.military_pressure + 0.08
        out.recent_losses = out.recent_losses + 0.05
        out.hidden_affinity = out.hidden_affinity - 0.03
    end
    -- Ch. 6: favorable position sharpens decisive strike weighting
    if ff.verdict == "favorable" and ff.method >= 0.60 then
        out.military_pressure = out.military_pressure + 0.06
        out.hidden_affinity = out.hidden_affinity + 0.03
    end

    for k, v in pairs(out) do
        out[k] = clamp(v, 0.03, 0.50)
    end
    return out
end

-- ---------------------------------------------------------------- Comparative Read

function A.ArtOfWarCompare(attFac, defFac, opts)
    opts = type(opts) == "table" and opts or {}
    local attOpts = type(opts.attOpts) == "table" and opts.attOpts or opts
    local defOpts = type(opts.defOpts) == "table" and opts.defOpts or {}
    if defOpts.foreign == nil and not (opts.defPic or opts.enemyPic) then defOpts.foreign = true end   -- build 1023: the enemy is foreign
    local att = A.ArtOfWarFiveFactors(attFac, opts.attPic or opts.playerPic, attOpts)
    local def = A.ArtOfWarFiveFactors(defFac, opts.defPic or opts.enemyPic, defOpts)

    if not def.observed then
        return {
            observed = false,
            attacker = att,
            defender = def,
            comparison = "unknown",
            margin = nil,
            advisory = "Dispositions of " .. facLabel(defFac) .. " are unobserved; scout before committing.",
        }
    end

    if not att.observed then
        local adv = string.format("%s appears %s (overall %.2f, weakest: %s); own fleet census incomplete.",
            facLabel(defFac), def.verdict, def.overall, def.weakest)
        return {
            observed = true,
            attacker = att,
            defender = def,
            comparison = "target_only",
            margin = nil,
            advisory = adv,
        }
    end

    local margin = att.overall - def.overall
    local cmp = "even"
    local adv
    if att.verdict == "unwinnable" or margin <= -0.12 then
        cmp = "disadvantage"
        adv = string.format("Unfavorable balance against %s (margin %+.2f); avoid pitched attack and address %s first.",
            facLabel(defFac), margin, att.weakest)
    elseif margin >= 0.12 then
        cmp = "advantage"
        adv = string.format("Favorable balance against %s (margin %+.2f); press enemy weakness in %s while guarding %s.",
            facLabel(defFac), margin, def.weakest, att.weakest)
    else
        adv = string.format("Even balance against %s (margin %+.2f); hold steady ground and watch %s.",
            facLabel(defFac), margin, att.weakest)
    end

    return {
        observed = true,
        attacker = att,
        defender = def,
        comparison = cmp,
        margin = margin,
        advisory = adv,
    }
end

-- ---------------------------------------------------------------- Consumers: Council, SITREP & War Briefing

local function hasWarMove(legal)
    for _, m in ipairs(legal or {}) do
        if type(m) == "table" and WAR_MOVES[low(m.kind)] then return true end
    end
    return false
end

function A.ArtOfWarCouncilBlock(fac, pic, legal)
    if A.ARTOFWAR and A.ARTOFWAR.councilPrompt == false then return nil end
    if type(pic) ~= "table" then return nil end
    local atWar = type(pic.wars) == "table" and #pic.wars > 0
    if not atWar and not hasWarMove(legal) then return nil end

    local ff = A.ArtOfWarFiveFactors(fac, pic)
    if not ff.observed then return nil end

    local header = A.ArtOfWarOfficersEnabled()
        and "\nPRE-WAR FIVE-FACTOR ASSESSMENT (Laying Plans):"
        or "\nPRE-WAR FIVE-FACTOR ASSESSMENT:"
    return header .. "\n"
        .. string.format("- Way %.2f (%s) | Heaven %.2f (%s) | Earth %.2f (%s) | Command %.2f (%s) | Method %.2f (%s)",
            ff.way, ff.factors.way.band,
            ff.heaven, ff.factors.heaven.band,
            ff.earth, ff.factors.earth.band,
            ff.command, ff.factors.command.band,
            ff.method, ff.factors.method.band)
        .. "\n"
        .. string.format("- Overall: %s (%.2f); posture: %s; weakest factor: %s.",
            ff.verdict, ff.overall, ff.posture, ff.weakest)
end

function A.ArtOfWarSitrepLine(enemyFac, opts)
    local f = low(enemyFac)
    if f == "" then return "" end
    local fo = {}
    for k, v in pairs(type(opts) == "table" and opts or {}) do fo[k] = v end
    fo.foreign = true   -- build 1023: an officer reads an enemy from the public record, never from its census picture
    local ff = A.ArtOfWarFiveFactors(f, nil, fo)
    if not ff.observed then return "" end
    local prefix = A.ArtOfWarOfficersEnabled() and "Laying Plans - " or "Five-factor read - "
    return prefix .. string.format("%s appears %s (%.2f; weakest %s; suggested posture: %s)",
        facLabel(f), ff.verdict, ff.overall, ff.weakest, ff.posture)
end

function A.ArtOfWarWarBriefing(enemyFac, opts)
    local f = low(enemyFac)
    local cmp = A.ArtOfWarCompare("player", f, opts)
    local framed = A.ArtOfWarOfficersEnabled()
    local title = framed and "Pre-war five-factor briefing (Laying Plans)" or "Pre-war five-factor briefing"
    local text = title .. " for " .. facLabel(f) .. ": " .. cmp.advisory
    return {
        ok = true,
        enemy = f,
        enemyName = facLabel(f),
        observed = cmp.observed,
        player = cmp.attacker,
        target = cmp.defender,
        comparison = cmp.comparison,
        margin = cmp.margin,
        verdict = cmp.defender.verdict,
        posture = cmp.attacker.posture,
        advisory = cmp.advisory,
        framed = framed,
        text = text,
    }
end

log("aic_artofwar.lua loaded")
