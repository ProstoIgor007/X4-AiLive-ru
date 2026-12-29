-- aic_coalition_wave.lua - SPEC-COALITION-1 S1+S2 (#173):
-- Event-driven coalition wave state machine:
--   Phase 0 Calm -> Phase 1 Murmurs (S1: news, cooler envoys, dossier WhoFearsYou)
--   -> Phase 2 Grievance (S1: hostile council acts / high alarm -> denouncement wave)
--   -> Phase 3 Entente (S2: mutually compatible alarmed realms form a named defensive pact,
--      with #161 constitutional commitment/ratification & storyline beat)
--   -> Phase 6 Ebb (natural decay & dissolution when alarmed count falls below threshold or mode excludes target)
--
-- Keeps: zero LLM calls, strict fog-of-war via aic_coalition threat matrix, Xenon/Kha'ak uniting-only
-- (never coalition members), zero edits to aic_coalition.lua, zero silent relation mutations,
-- zero spawned fleets, #781 GuardStore save safety, p_coalitionMode / p_coalitionWars controls.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m)
    if DebugError then DebugError("[AICHAT][COALITION_WAVE] " .. tostring(m)) end
end

local function ledgerLog(m)
    if DebugError then DebugError("AIC LEDGER " .. tostring(m)) end
end

local TOKEN = "aic_coalition_wave"
A.COALITION_WAVE_V = 1
A.COALITION_WAVE = A.COALITION_WAVE or { wars = 1 }   -- 1 = FULL, 0 = WORDS ONLY

A.COALITION_PHASES = {
    [0] = "calm",
    [1] = "murmurs",
    [2] = "grievance",
    [3] = "entente",
    [4] = "ultimatum",
    [5] = "war",
    [6] = "ebb",
}

A.COALITION_HOSTILE_MOVES = {
    blockade = true,   -- CLAUDE build 995 (#179): a council's blockade turned a realm's ships back
    denounce = true,
    sanction = true,
    embargo = true,
    worsen = true,
    ultimatum = true,
    break_alliance = true,
    declare_war = true,
}

A.COALITION_WAVE_LIMITS = {
    history = 30,
    grievancesPerTarget = 16,
    grievanceTtlS = 72 * 3600,
    grievanceThreat = 0.60,
    compatMinRel = -0.10,
    -- CLAUDE (Gemini offline) #173 FIX build 971: the wave builds over game time - at most one phase step per evaluation, and
    -- a phase is held at least this long (game seconds) before the next step (live 970: calm -> entente in one tick)
    dwellS = { [1] = 6 * 3600, [2] = 12 * 3600 },
}

local NON_MEMBER = {
    xenon = true,
    khaak = true,
    civilian = true,
    criminal = true,
    smuggler = true,
    visitor = true,
    ownerless = true,
    outlaw = true,
}

local NAME_A = { "Concord", "Pact", "Compact", "League", "Accord", "Entente" }
local NAME_B = { "Southern Gates", "Outer Lanes", "Free Realms", "Frontier", "Core Worlds", "Common Defence" }

local function trim(s)
    return tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function low(s)
    return trim(s):lower()
end

local function int(v)
    return math.floor(tonumber(v) or 0)
end

local function nowS(override)
    if tonumber(override) then return tonumber(override) end
    if GetCurTime then
        local ok, t = pcall(GetCurTime)
        if ok and tonumber(t) then return tonumber(t) end
    end
    return 0
end

local function facLabel(fid)
    local f = low(fid)
    if f == "" or f == "none" or f == "self" then return "the realm" end
    if f == "player" then return "your empire" end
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

local function isDisallowedMember(f)
    local nonMem = (type(A.COALITION_NON_MEMBER) == "table" and A.COALITION_NON_MEMBER) or NON_MEMBER
    if nonMem[f] or NON_MEMBER[f] then return true end
    if type(A.InfBehaviorKind) == "function" and A.InfBehaviorKind(f) ~= "normal" then return true end
    return false
end

local function isNormalMember(fac, targetFac)
    local f = low(fac)
    if f == "" or (targetFac and f == low(targetFac)) then return false end
    if isDisallowedMember(f) then return false end
    if type(A.CoalitionMode) == "function" and A.CoalitionMode() == 1 and f == "player" then
        return false
    end
    return true
end

local function coalitionMode()
    if type(A.CoalitionMode) == "function" then return A.CoalitionMode() end
    return tonumber(A.COALITION and A.COALITION.mode) or 2
end

local function coalitionTargetEnabled(target)
    if coalitionMode() == 0 then return false end
    if type(A.CoalitionEnabled) == "function" then
        return A.CoalitionEnabled(target)
    end
    if coalitionMode() == 1 and low(target) == "player" then return false end
    return true
end

-- ---------------------------------------------------------------- settings

function A.CoalitionWarsMode()
    local w = tonumber(A.COALITION_WAVE and A.COALITION_WAVE.wars)
    if w == nil then return 1 end
    return (w == 0) and 0 or 1
end

function A.CoalitionSetWarsMode(v)
    local n = (tonumber(v) == 0 or v == false) and 0 or 1
    A.COALITION_WAVE = A.COALITION_WAVE or {}
    A.COALITION_WAVE.wars = n
    return true
end

-- ---------------------------------------------------------------- state & GuardStore

local function newState()
    return {
        v = A.COALITION_WAVE_V,
        seq = 0,
        waves = {},
        history = {},
        grievances = {},
        stats = {
            murmurs = 0,
            grievances = 0,
            ententes = 0,
            ebbs = 0,
            ratifications = 0,
            newsEmitted = 0,
        },
    }
end

A._coalitionWave = A._coalitionWave or newState()
if A._coalitionWaveLoaded == nil then A._coalitionWaveLoaded = (A.LoadCard == nil) end

local function ensureState()
    if type(A._coalitionWave) ~= "table" then A._coalitionWave = newState() end
    local S = A._coalitionWave
    S.v = A.COALITION_WAVE_V
    S.seq = int(S.seq)
    S.waves = type(S.waves) == "table" and S.waves or {}
    S.history = type(S.history) == "table" and S.history or {}
    S.grievances = type(S.grievances) == "table" and S.grievances or {}
    S.stats = type(S.stats) == "table" and S.stats or {}
    local def = newState().stats
    for k, v in pairs(def) do
        if S.stats[k] == nil then S.stats[k] = v end
    end
    return S
end

local function cloneMembers(src)
    local out = {}
    for _, m in ipairs(src or {}) do
        if type(m) == "table" then
            out[#out + 1] = {
                fac = low(m.fac),
                threat = tonumber(m.threat) or 0,
                ratified = (m.ratified == true),
                binds = tostring(m.binds or "council"),
                check_body = tostring(m.check_body or "council"),
                label = tostring(m.label or ""),
            }
        end
    end
    return out
end

local function cloneWave(w)
    if type(w) ~= "table" then return nil end
    return {
        id = trim(w.id),
        target = low(w.target),
        phase = int(w.phase),
        phaseName = A.COALITION_PHASES[int(w.phase)] or "calm",
        name = trim(w.name),
        leader = low(w.leader),
        created_t = int(w.created_t),
        updated_t = int(w.updated_t),
        phase_t = int(w.phase_t or w.updated_t),
        ebb_reason = trim(w.ebb_reason),
        maxThreat = tonumber(w.maxThreat) or 0,
        members = cloneMembers(w.members),
        alarmed = cloneMembers(w.alarmed),
    }
end

local function saveSt()
    local S = ensureState()
    if not (A.StoreCard and A.NewCard) then
        A._coalitionWaveSavePending = true
        return false
    end
    if not A._coalitionWaveLoaded and A.LoadCard then
        A._coalitionWaveSavePending = true
    end
    local card = A.NewCard()
    card.cwV = A.COALITION_WAVE_V
    card.seq = int(S.seq)
    card.waves = {}
    for k, w in pairs(S.waves) do
        local cw = cloneWave(w)
        if cw then card.waves[k] = cw end
    end
    card.history = {}
    for _, w in ipairs(S.history) do
        local cw = cloneWave(w)
        if cw then card.history[#card.history + 1] = cw end
    end
    card.grievances = {}
    for t, rows in pairs(S.grievances) do
        card.grievances[t] = {}
        for _, g in ipairs(rows) do
            card.grievances[t][#card.grievances[t] + 1] = {
                actor = low(g.actor), kind = low(g.kind), t = int(g.t)
            }
        end
    end
    card.stats = {}
    for k, v in pairs(S.stats) do card.stats[k] = int(v) end
    A._coalitionWaveSavePending = nil
    return A.StoreCard(TOKEN, card)
end

local function hydrateSt()
    if A._coalitionWaveHydrated or not A.LoadCard then return end
    A._coalitionWaveHydrated = true
    A.LoadCard(TOKEN, function(card)
        A._coalitionWaveLoaded = true
        local S = ensureState()
        if type(card) == "table" then
            if int(card.seq) > S.seq then S.seq = int(card.seq) end
            if type(card.waves) == "table" then
                for k, w in pairs(card.waves) do
                    if not S.waves[k] then
                        local cw = cloneWave(w)
                        if cw then S.waves[k] = cw end
                    end
                end
            end
            if type(card.history) == "table" then
                local seen = {}
                for _, w in ipairs(S.history) do seen[w.id] = true end
                local merged = {}
                for _, w in ipairs(card.history) do
                    local cw = cloneWave(w)
                    if cw and not seen[cw.id] then
                        merged[#merged + 1] = cw
                        seen[cw.id] = true
                    end
                end
                for _, w in ipairs(S.history) do merged[#merged + 1] = w end
                while #merged > A.COALITION_WAVE_LIMITS.history do table.remove(merged, 1) end
                S.history = merged
            end
            if type(card.grievances) == "table" then
                for t, rows in pairs(card.grievances) do
                    if not S.grievances[t] then
                        S.grievances[t] = {}
                        for _, g in ipairs(rows or {}) do
                            S.grievances[t][#S.grievances[t] + 1] = {
                                actor = low(g.actor), kind = low(g.kind), t = int(g.t)
                            }
                        end
                    end
                end
            end
            if type(card.stats) == "table" then
                for k, v in pairs(card.stats) do
                    if int(S.stats[k]) == 0 and int(v) > 0 then S.stats[k] = int(v) end
                end
            end
        end
        if A._coalitionWaveSavePending then saveSt() end
    end)
end

function A.CoalitionWaveHydrate()
    hydrateSt()
end

function A.CoalitionWaveSave()
    return saveSt()
end

function A.CoalitionWaveResetForTest(ready)
    A._coalitionWave = newState()
    A._coalitionWaveHydrated = false
    A._coalitionWaveLoaded = (ready == true) or (A.LoadCard == nil)
    A._coalitionWaveSavePending = nil
    return true
end

-- ---------------------------------------------------------------- naming, compatibility & #161 commitment

function A.CoalitionWaveName(targetFac, members, seed)
    local S = ensureState()
    local taken = {}
    for _, w in pairs(S.waves) do
        if w.name and w.name ~= "" then taken[w.name] = true end
    end
    local raw = tostring(seed or "") .. ":" .. low(targetFac) .. ":" .. tostring(#(members or {}))
    local h = 0
    for i = 1, #raw do h = (h * 33 + raw:byte(i)) % 1000003 end
    for k = 0, #NAME_A * #NAME_B - 1 do
        local a = NAME_A[((h + k) % #NAME_A) + 1]
        local b = NAME_B[((math.floor(h / 7) + k * 3) % #NAME_B) + 1]
        local candidate = "The " .. a .. " of the " .. b
        if not taken[candidate] then return candidate end
    end
    return "The " .. NAME_A[1] .. " of the " .. NAME_B[1]
end

local function relationBetween(strat, a, b)
    local fa, fb = low(a), low(b)
    if type(strat) ~= "table" then return 0, false end
    local atWar = false
    local bestRel = 0
    local function inspectSide(x, y)
        local pic = strat[x]
        if type(pic) ~= "table" then return end
        for _, w in ipairs(pic.wars or {}) do
            if w and low(w.enemy) == y then atWar = true end
        end
        if type(pic.rels) == "table" and tonumber(pic.rels[y]) then
            bestRel = tonumber(pic.rels[y])
        end
    end
    inspectSide(fa, fb)
    inspectSide(fb, fa)
    if type(A.WarLedger) == "function" then
        local ok, row = pcall(A.WarLedger, fa, fb)
        if ok and type(row) == "table" and not row.closed and (tonumber(row.since) or 0) > 0 then
            atWar = true
        end
    end
    return bestRel, atWar
end

function A.CoalitionMembersCompatible(fa, fb, stratOverride)
    fa, fb = low(fa), low(fb)
    if fa == "" or fb == "" or fa == fb then return false end
    if isDisallowedMember(fa) or isDisallowedMember(fb) then return false end
    local strat = type(stratOverride) == "table" and stratOverride or A._strat
    local rel, atWar = relationBetween(strat, fa, fb)
    if atWar then return false end
    if rel < A.COALITION_WAVE_LIMITS.compatMinRel then return false end
    return true
end

local function memberCommitment(obsFac)
    local f = low(obsFac)
    if type(A.FactionConstitution) == "function" then
        local ok, c = pcall(A.FactionConstitution, f)
        if ok and type(c) == "table" then
            local ratified = (c.binds == "now")
            return {
                binds = tostring(c.binds or "council"),
                ratified = ratified,
                check_body = tostring(c.check_body or "council"),
                label = ratified and ("bound (" .. tostring(c.check_body or "direct") .. ")")
                    or ("pending ratification (" .. tostring(c.check_body or "council") .. ")"),
            }
        end
    end
    return {
        binds = "council",
        ratified = false,
        check_body = "council",
        label = "pending ratification (council)",
    }
end

local function selectCompatibleCluster(alarmed, stratOverride)
    local best = {}
    for _, anchor in ipairs(alarmed or {}) do
        local group = { anchor }
        for _, cand in ipairs(alarmed or {}) do
            if cand.fac ~= anchor.fac then
                local fitsAll = true
                for _, chosen in ipairs(group) do
                    if not A.CoalitionMembersCompatible(chosen.fac, cand.fac, stratOverride) then
                        fitsAll = false
                        break
                    end
                end
                if fitsAll then group[#group + 1] = cand end
            end
        end
        if #group > #best then best = group end
    end
    return best
end

-- ---------------------------------------------------------------- event & chronicle emitters

local function emitNews(kind, fa, fb, msg, subtype)
    local S = ensureState()
    S.stats.newsEmitted = S.stats.newsEmitted + 1
    if type(A.AddWorldEvent) == "function" then
        A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, kind, fa, fb, msg, (A.GameDay and A.GameDay()) or 0, {
            u = subtype or kind,
            vis = "public",
        })
    end
end

local function busEmit(subtype, who, target, msg)
    local fn = rawget(A, "BusEmit")
    if type(fn) ~= "function" then return end
    pcall(fn, {
        type = "diplomacy",
        subtype = subtype,
        who = who,
        faction = who,
        target = target,
        what = msg,
        vis = "public",
        act = true,
    })
end

local function archiveWave(S, targetKey, wave, reason, now)
    wave.phase = 6
    wave.phaseName = "ebb"
    wave.ebb_reason = trim(reason ~= "" and reason or "threat subsided")
    wave.updated_t = int(now)
    S.waves[targetKey] = nil
    S.history[#S.history + 1] = cloneWave(wave)
    while #S.history > A.COALITION_WAVE_LIMITS.history do
        table.remove(S.history, 1)
    end
    S.stats.ebbs = S.stats.ebbs + 1

    local tName = facLabel(wave.target)
    local msg = (wave.name ~= "" and (wave.name .. " dissolved") or ("Coalition murmurs against " .. tName .. " subsided"))
        .. " (" .. wave.ebb_reason .. ")."
    emitNews("shift", wave.leader ~= "" and wave.leader or "coalition", wave.target, msg, "coalition_ebb")
    busEmit("coalition_ebb", wave.leader, wave.target, msg)
    ledgerLog(string.format("act=coalition_ebb target=%s name=%s reason=%s", wave.target, wave.name, wave.ebb_reason))
end

-- ---------------------------------------------------------------- Grievances & Phase Transitions

function A.CoalitionWaveRecordGrievance(actorFac, targetFac, kind, now)
    local actor = low(actorFac)
    local target = low(targetFac)
    local k = low(kind)
    if actor == "" or target == "" or actor == target or not A.COALITION_HOSTILE_MOVES[k] then
        return false
    end
    if not isNormalMember(actor, target) then return false end
    local S = ensureState()
    local list = S.grievances[target] or {}
    list[#list + 1] = { actor = actor, kind = k, t = int(now or nowS()) }
    while #list > A.COALITION_WAVE_LIMITS.grievancesPerTarget do
        table.remove(list, 1)
    end
    S.grievances[target] = list
    saveSt()
    return true
end

local function hasRecentGrievance(S, target, alarmedList, now)
    local list = S.grievances[target] or {}
    local ttl = A.COALITION_WAVE_LIMITS.grievanceTtlS
    local alarmSet = {}
    for _, a in ipairs(alarmedList or {}) do alarmSet[a.fac] = true end
    for _, g in ipairs(list) do
        if (now - int(g.t)) <= ttl and alarmSet[g.actor] then
            return true, g.actor   -- build 1023 (#173 review P2): who actually made the move
        end
    end
    return false
end

function A.CoalitionWaveEvaluate(opts)
    opts = type(opts) == "table" and opts or {}
    local mode = coalitionMode()
    if mode == 0 then
        return { ok = false, reason = "coalitions disabled", changed = {} }
    end

    local mat = type(opts.matrix) == "table" and opts.matrix
        or (type(A.CoalitionThreatMatrix) == "function" and A.CoalitionThreatMatrix(opts))
        or nil
    if type(mat) ~= "table" or not mat.available then
        return { ok = false, reason = (mat and mat.reason) or "threat matrix unavailable", changed = {} }
    end

    local S = ensureState()
    local now = nowS(opts.now)
    local strat = type(opts.strat) == "table" and opts.strat or A._strat
    local changed = {}
    local seenTargets = {}

    for _, tRow in ipairs(mat.targets or {}) do
        local target = low(tRow.fac)
        if target ~= "" and coalitionTargetEnabled(target) then
            seenTargets[target] = true
            local alarmed = {}
            local maxT = 0
            for _, obs in ipairs(tRow.alarmedObservers or {}) do
                local of = low(obs.observer or obs.fac)
                if isNormalMember(of, target) then
                    local com = memberCommitment(of)
                    alarmed[#alarmed + 1] = {
                        fac = of,
                        threat = tonumber(obs.threat) or 0,
                        ratified = com.ratified,
                        binds = com.binds,
                        check_body = com.check_body,
                        label = com.label,
                    }
                    maxT = math.max(maxT, tonumber(obs.threat) or 0)
                end
            end

            if #alarmed >= 2 then
                local w = S.waves[target]
                local stepped = false   -- CLAUDE (Gemini offline) #173: one phase step per evaluation
                if not w then
                    -- Phase 0 Calm -> Phase 1 Murmurs (S1)
                    S.seq = S.seq + 1
                    local leader = alarmed[1].fac
                    w = {
                        id = "cw_" .. tostring(S.seq),
                        target = target,
                        phase = 1,
                        phaseName = "murmurs",
                        name = "",
                        leader = leader,
                        created_t = int(now),
                        updated_t = int(now),
                        phase_t = int(now),
                        ebb_reason = "",
                        maxThreat = maxT,
                        members = cloneMembers(alarmed),
                        alarmed = cloneMembers(alarmed),
                    }
                    S.waves[target] = w
                    stepped = true
                    S.stats.murmurs = S.stats.murmurs + 1
                    changed[#changed + 1] = { target = target, phase = 1 }

                    local msg = facLabel(leader) .. " analysts warn of rising power in " .. facLabel(target)
                        .. " (" .. tostring(#alarmed) .. " realms alarmed)."
                    emitNews("shift", leader, target, msg, "coalition_murmur")
                    busEmit("coalition_murmur", leader, target, msg)
                    ledgerLog(string.format("act=coalition_murmur target=%s leader=%s alarmed=%d", target, leader, #alarmed))
                else
                    w.alarmed = cloneMembers(alarmed)
                    w.maxThreat = maxT
                    w.updated_t = int(now)
                end

                -- Phase 1 Murmurs -> Phase 2 Grievance (S1)
                -- CLAUDE (Gemini offline) #173 FIX: spec 3.3 - grievance comes from a council's recorded hostile move
                -- (denounce, sanction, embargo...), never from the threat level alone. Xenon and Kha'ak are never denounced by
                -- a council; an alarmed realm at war with them counts as its standing grievance.
                local function dwelt(ph) return (now - int(w.phase_t or w.updated_t)) >= ((A.COALITION_WAVE_LIMITS.dwellS or {})[ph] or 0) end
                if w.phase == 1 and not stepped and dwelt(1) then
                    local standing, by = false, nil
                    if NON_MEMBER[target] then
                        for _, a in ipairs(alarmed) do
                            local _, atWar = relationBetween(strat, a.fac, target)
                            if atWar then standing, by = true, a.fac break end
                        end
                    end
                    local recent, actor = hasRecentGrievance(S, target, alarmed, now)
                    if recent then by = actor end
                    -- build 1023 (#173 review P2 on 971): the grievance is the denouncing realm's, not the wave leader's
                    local denouncer = by or w.leader
                    if recent or standing then
                        w.phase = 2
                        w.phaseName = "grievance"
                        w.updated_t = int(now)
                        w.phase_t = int(now)
                        stepped = true
                        S.stats.grievances = S.stats.grievances + 1
                        changed[#changed + 1] = { target = target, phase = 2 }

                        local msg = facLabel(denouncer) .. " denounces the growing threat of " .. facLabel(target)
                            .. "; neighbours draw together."
                        emitNews("shift", denouncer, target, msg, "coalition_grievance")
                        busEmit("coalition_grievance", denouncer, target, msg)
                        ledgerLog(string.format("act=coalition_grievance target=%s by=%s leader=%s", target, denouncer, w.leader))
                    end
                end

                -- Phase 2 Grievance -> Phase 3 Entente (S2)
                if w.phase == 2 and not stepped and dwelt(2) then
                    local cluster = selectCompatibleCluster(alarmed, strat)
                    if #cluster >= 2 then
                        w.leader = cluster[1].fac
                        w.members = cloneMembers(cluster)
                        if w.name == "" then
                            w.name = A.CoalitionWaveName(target, cluster, w.id)
                        end
                        w.phase = 3
                        w.phaseName = "entente"
                        w.updated_t = int(now)
                        w.phase_t = int(now)
                        stepped = true
                        S.stats.ententes = S.stats.ententes + 1
                        changed[#changed + 1] = { target = target, phase = 3 }

                        local mLabels = {}
                        for _, m in ipairs(cluster) do mLabels[#mLabels + 1] = facLabel(m.fac) end
                        local msg = w.name .. " formed by " .. table.concat(mLabels, ", ")
                            .. " against " .. facLabel(target) .. "."
                        emitNews("shift", w.leader, target, msg, "coalition_entente")
                        busEmit("coalition_entente", w.leader, target, msg)
                        ledgerLog(string.format("act=coalition_entente target=%s name=%s leader=%s members=%d",
                            target, w.name, w.leader, #cluster))
                        if type(A.StoryBeat) == "function" and cluster[2] then
                            pcall(A.StoryBeat, "pact", cluster[1].fac, cluster[2].fac, "accept_alliance", msg, nil, now)
                        end
                    end
                end
            elseif S.waves[target] then
                archiveWave(S, target, S.waves[target], "alarmed realms dropped below two", now)
                changed[#changed + 1] = { target = target, phase = 6 }
            end
        end
    end

    -- Natural ebb for any active wave whose target is no longer present or excluded by mode
    local toEbb = {}
    for targetKey, w in pairs(S.waves) do
        if not seenTargets[targetKey] then
            toEbb[#toEbb + 1] = { key = targetKey, wave = w }
        end
    end
    for _, item in ipairs(toEbb) do
        local why = coalitionTargetEnabled(item.key) and "threat subsided below alarm threshold" or "excluded by settings"
        archiveWave(S, item.key, item.wave, why, now)
        changed[#changed + 1] = { target = item.key, phase = 6 }
    end

    if #changed > 0 then saveSt() end
    return { ok = true, mode = mode, changed = changed }
end

function A.CoalitionWaveRatify(targetFac, memberFac, now)
    local target = low(targetFac)
    local member = low(memberFac)
    local S = ensureState()
    local w = S.waves[target]
    if not w then return false, "no active wave for target" end
    for _, m in ipairs(w.members or {}) do
        if m.fac == member then
            if not m.ratified then
                m.ratified = true
                m.label = "ratified (" .. tostring(m.check_body or "council") .. ")"
                S.stats.ratifications = S.stats.ratifications + 1
                w.updated_t = int(now or nowS())
                saveSt()
            end
            return true, cloneWave(w)
        end
    end
    return false, "member not in coalition"
end

function A.CoalitionWaveCanEscalateToWar(targetFac)
    if coalitionMode() == 0 then return false, "coalitions disabled" end
    if A.CoalitionWarsMode() == 0 then return false, "words only mode" end
    local target = low(targetFac)
    if not coalitionTargetEnabled(target) then return false, "target excluded" end
    local S = ensureState()
    local w = S.waves[target]
    if not w then return false, "no active coalition wave" end
    if w.phase < 3 then return false, "entente not formed" end
    -- build 1023 (#173 review P2): a ratification counts only while that member is still alarmed - a member that stopped
    -- fearing the target no longer carries the coalition into war on its old vote
    local alarmedNow = {}
    for _, a in ipairs(w.alarmed or {}) do alarmedNow[a.fac] = true end
    local ratified = 0
    for _, m in ipairs(w.members or {}) do
        if m.ratified and alarmedNow[m.fac] then ratified = ratified + 1 end
    end
    if ratified < 2 then return false, "awaiting constitutional ratification" end
    return true, cloneWave(w)
end

-- ---------------------------------------------------------------- S1+S2 Dossier & Envoy Getters

function A.CoalitionEnvoyTone(observerFac, targetFac)
    local target = low(targetFac ~= nil and targetFac ~= "" and targetFac or "player")
    local obs = low(observerFac)
    if coalitionMode() == 0 or not coalitionTargetEnabled(target) then
        return { cool = false, phase = 0, level = "normal", coalitionName = "", line = "" }
    end
    local S = ensureState()
    local w = S.waves[target]
    if not w or w.phase < 1 then
        return { cool = false, phase = 0, level = "normal", coalitionName = "", line = "" }
    end
    local found = nil
    for _, a in ipairs(w.alarmed or {}) do
        if a.fac == obs then found = a break end
    end
    for _, m in ipairs(w.members or {}) do
        if m.fac == obs then found = m break end
    end
    if not found then
        return { cool = false, phase = w.phase, level = "normal", coalitionName = w.name, line = "" }
    end
    if w.phase >= 3 then
        return {
            cool = true, phase = w.phase, level = "hostile_pact", coalitionName = w.name,
            line = facLabel(obs) .. " stands within " .. (w.name ~= "" and w.name or "a defensive entente") .. " against you.",
        }
    elseif w.phase == 2 then
        return {
            cool = true, phase = 2, level = "guarded", coalitionName = w.name,
            line = "Envoys from " .. facLabel(obs) .. " are cold and cite recent grievances.",
        }
    end
    return {
        cool = true, phase = 1, level = "cool", coalitionName = w.name,
        line = "Envoys from " .. facLabel(obs) .. " watch your fleet growth with uneasiness.",
    }
end

function A.CoalitionWhoFearsYou(targetFac)
    local target = low(targetFac ~= nil and targetFac ~= "" and targetFac or "player")
    local mode = coalitionMode()
    if mode == 0 then
        return { ok = false, reason = "coalitions disabled", target = target, mode = mode, phase = 0, realms = {} }
    end
    if not coalitionTargetEnabled(target) then
        return { ok = false, reason = "player excluded", target = target, mode = mode, phase = 0, realms = {} }
    end
    local S = ensureState()
    local w = S.waves[target]
    if not w then
        return {
            ok = true, target = target, mode = mode, phase = 0, phaseName = "calm",
            coalitionName = "", leader = "", alarmedCount = 0, realms = {},
            summary = "No coalition murmurs currently target " .. facLabel(target) .. ".",
        }
    end
    local realms = {}
    local memberSet = {}
    for _, m in ipairs(w.members or {}) do memberSet[m.fac] = m end
    for _, a in ipairs(w.alarmed or {}) do
        local m = memberSet[a.fac]
        local tone = A.CoalitionEnvoyTone(a.fac, target)
        realms[#realms + 1] = {
            fac = a.fac,
            name = facLabel(a.fac),
            threat = tonumber(a.threat) or 0,
            alarming = true,
            inEntente = (m ~= nil and w.phase >= 3),
            ratified = m and (m.ratified == true) or (a.ratified == true),
            commitment = (m and m.label) or a.label,
            tone = tone.level,
        }
    end
    local summary
    if w.phase >= 3 and w.name ~= "" then
        summary = string.format("%s (%s): %d realms united against %s.", w.name, w.phaseName, #w.members, facLabel(target))
    else
        summary = string.format("Coalition %s: %d realms alarmed by %s.", w.phaseName, #realms, facLabel(target))
    end
    return {
        ok = true,
        target = target,
        mode = mode,
        phase = w.phase,
        phaseName = w.phaseName,
        coalitionName = w.name,
        leader = w.leader,
        alarmedCount = #realms,
        realms = realms,
        summary = summary,
    }
end

function A.CoalitionActive(targetFac)
    local S = ensureState()
    return cloneWave(S.waves[low(targetFac)])
end

function A.CoalitionAllActive()
    local S = ensureState()
    local out = {}
    for _, w in pairs(S.waves) do out[#out + 1] = cloneWave(w) end
    table.sort(out, function(a, b) return a.target < b.target end)
    return out
end

function A.CoalitionHistory(limit)
    local S = ensureState()
    local n = math.min(#S.history, int(limit or A.COALITION_WAVE_LIMITS.history))
    local out = {}
    for i = #S.history - n + 1, #S.history do
        if i >= 1 then out[#out + 1] = cloneWave(S.history[i]) end
    end
    return out
end

function A.CoalitionWaveStats()
    local S = ensureState()
    local activeN = 0
    for _ in pairs(S.waves) do activeN = activeN + 1 end
    local copy = { activeCount = activeN, historyCount = #S.history }
    for k, v in pairs(S.stats) do copy[k] = v end
    return copy
end

-- ---------------------------------------------------------------- GuardStore & Event Wiring

if A.GuardStore then
    A.GuardStore(TOKEN, saveSt, hydrateSt)
end

if RegisterEvent then
    RegisterEvent("AIChat.coalition_power_done", function()
        if coalitionMode() > 0 then A.CoalitionWaveEvaluate() end
    end)
    RegisterEvent("AIChat.strat_applied", function(_, param)
        local p = {}
        if type(param) == "table" then
            p = param
        else
            for pair in string.gmatch(tostring(param or ""), "([^|]+)") do
                local eq = string.find(pair, "=", 1, true)
                if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
            end
        end
        if p.fac and p.target and p.kind and (p.bad == nil or p.bad == "") then
            A.CoalitionWaveRecordGrievance(p.fac, p.target, p.kind)
        end
    end)
    RegisterEvent("AIChat.mod_reset", function()
        A._coalitionWave = newState()
        A._coalitionWaveHydrated = false
        A._coalitionWaveLoaded = (A.LoadCard == nil)
        A._coalitionWaveSavePending = nil
    end)
end

log("aic_coalition_wave.lua loaded")
