-- aic_aiespionage.lua - THE THIRD LEG: AI -> AI ESPIONAGE (#551, GH #16 s8b-s8d).
--
-- "The galaxy has exactly one thing worth spying on - the player." The existing loop, run with a different owner (#550):
--   s8b  an AI faction places an agent inside another faction - since #882 slice B ONLY BECAUSE IT DECIDED TO (aic_spydecide.lua:
--        motives, a sitting, a closed menu; nothing automatic), with orders and a term. Abstract: no NPC is spawned
--        (conservation). Under orders to collect, the agent reads what an insider of its target holds (HeldSecrets, the same
--        faction-agnostic gate the player's agents use) into its OWNER's ledger (RecordIntel(entry, owner)).
--   s8c  spying is what gets you caught: risk grows with every report; a burned agent becomes a world event (news).
--   s8d  COUNTER-INTELLIGENCE HEAT: a faction that burns a spy tightens up - its heat raises the exposure risk of EVERY
--        agent inside it, the player's included (EspionageTick reads AI_Influence.CounterIntelHeat). Heat decays.
-- Rides the 15-min espionage tick (EspionageTick is wrapped; the MD tick calls it by name at call time).
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][AIESP] " .. tostring(msg)) end
end

local TOKEN = "aic_ai_agents"
local MAX_AGENTS, WINDOW_DAYS, REPORT_RISK, HEAT_BURN, HEAT_DECAY = 6, 30, 4, 15, 2
local PLAYER_AGENTS = 2   -- #718 agents working the player, on top of MAX_AGENTS
-- #559 EMBED-AND-RISE: an agent starts with the access of a mid-ranking insider ("med": terms, not strategy) and
-- after RISE_DAYS in place has risen to "high" - where a standing posture (secret-strategic) becomes readable.
-- Before this every AI agent read at "med" forever, so no strategic secret could ever be collected.
local RISE_DAYS = 24
AI_Influence.AIESP = { MAX_AGENTS = MAX_AGENTS, WINDOW_DAYS = WINDOW_DAYS, HEAT_BURN = HEAT_BURN, RISE_DAYS = RISE_DAYS, PLAYER_AGENTS = PLAYER_AGENTS }

-- pure: the access an AI agent has reached after (day - placed) days in place
function AI_Influence.AiAgentTier(placed, day)
    return ((tonumber(day) or 0) - (tonumber(placed) or 0) >= RISE_DAYS) and "high" or "med"
end
AI_Influence._ciHeat = AI_Influence._ciHeat or {}

local function hash(s)
    local h = 5381
    s = tostring(s)
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return h
end

local FILED_MAX = 24
-- #16: compact origin-observation digest so a standing agent never re-files the same event as fresh intel,
-- while keeping aic_ai_agents well below CARD_MAX_BYTES (12000) across 6 full agents.
function AI_Influence.AiEspObsKey(s)
    if type(s) ~= "table" then return "" end
    local sid = tostring(s.sid or "")
    local skey = tostring(s.skey or sid)
    local od = tonumber(s.d)
    local tt = tostring(s.tt or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
    if sid == "" and skey == "" and tt == "" then return "" end
    local raw = sid .. "|" .. skey .. "|" .. (od and tostring(od) or "") .. "|" .. tt
    return string.format("%08x:%s", hash(raw), od and tostring(od) or "")
end

-- pure: the faction pairs at odds. #551b PRIMARY SOURCE = the engine's own relations, the newscast's hot pairs
-- ("argon~xenon=war;argon~yaki=hostile;" - MD relationto buckets), wars first. Live, no war/shift world event is ever
-- emitted outside a self-test, so world events alone placed nobody. Never the player; Xenon/Kha'ak neither run nor host.
local NOSPY = { player = true, xenon = true, khaak = true }
-- #559 GH #2 enh.2 (SPEC-412 s3, "mandates are the best intelligence"): the PLAYER can be a TARGET - a faction the
-- engine has at war/hostile with the player runs collection against the player's posture. Never an OWNER: the
-- player's own agents are the #290 system. Xenon / Kha'ak still neither run nor host agents.
local NOTARGET = { xenon = true, khaak = true }
function AI_Influence.AiEspPairs(evts, day, hot)
    -- #551c ENGINE TRUTH ONLY. World events are not a hostility source: a diplomacy `shift` (ai_influence_diplomacy.xml)
    -- can be a pact as easily as a quarrel and does not say which - live, a shift placed a Buccaneer agent inside the Free
    -- Families, who are not at odds in the engine. `evts`/`day` are kept in the signature for callers; unused.
    local pairs_, seen = {}, {}
    for _, want in ipairs({ "war", "hostile" }) do
        for a, b, bucket in tostring(hot or ""):gmatch("([%w_]+)~([%w_]+)=(%a+);") do
            if bucket == want then
                for _, pr in ipairs({ { a, b }, { b, a } }) do
                    local k = pr[1] .. ">" .. pr[2]
                    if not NOSPY[pr[1]] and not NOTARGET[pr[2]] and not seen[k] then
                        seen[k] = true; pairs_[#pairs_ + 1] = { owner = pr[1], target = pr[2] }
                    end
                end
            end
        end
    end
    return pairs_
end

-- pure: the hot pairs to use this tick - the live newscast's when there is one (and remembered on the card),
-- else the last one the card remembers, else nil (nil = "unknown": no placement and, crucially, no recall)
function AI_Influence.AiEspHot(card, live)
    if type(live) == "string" and live ~= "" then
        if type(card) == "table" then card.hot = live end
        return live
    end
    return (type(card) == "table" and type(card.hot) == "string" and card.hot ~= "") and card.hot or nil
end

-- #78 SPEC-ESP-COLLECT-1: deterministic insider & operational holdings from hydrated council/econ/treasury/front/knowledge stores.
-- Zero LLM calls, zero fabricated facts (cold/unread stores return {}), origin-epoch keyed so AiEspObsKey files each state once.
local FHS_TIER = { low = 1, med = 2, high = 3 }
local function fhsName(id)
    if id == "player" then return "your organisation" end
    if AI_Influence.FactionName then
        local ok, n = pcall(AI_Influence.FactionName, id)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    return "the realm"
end
local function fhsDomOk(vdom, edom)
    if edom == "" or vdom:find(",all,", 1, true) ~= nil then return true end
    return vdom:find("," .. edom .. ",", 1, true) ~= nil
end
local function fhsPlayerDom(text)
    local low = tostring(text or ""):lower()
    if low:find("trade", 1, true) or low:find("supply", 1, true) or low:find("ware", 1, true) or low:find("cargo", 1, true) then
        return "economic"
    end
    if low:find("envoy", 1, true) or low:find("treaty", 1, true) or low:find("council", 1, true) or low:find("sanction", 1, true) then
        return "political"
    end
    return "military"
end
function AI_Influence.FactionHeldSecrets(viewer, want)
    if AI_Influence.ESPIONAGE_ENABLED == false then return {} end
    viewer = type(viewer) == "table" and viewer or {}
    local vfac = tostring(viewer.faction_id or "")
    local limit = math.max(0, math.min(12, math.floor(tonumber(want) or 3)))
    local rank = FHS_TIER[tostring(viewer.tier or "low")] or 1
    if vfac == "" or NOTARGET[vfac] or limit == 0 or rank < 2 then return {} end
    local vdom = "," .. tostring(viewer.domain or "") .. ","
    local vtok = tostring(viewer.token or "")
    local isNpcToken = vtok:match("^npcm?%d+$") ~= nil
    local out = {}
    local function push(item)
        if #out < limit then out[#out + 1] = item end
    end

    if vfac == "player" then
        local K = AI_Influence._know
        if type(K) ~= "table" or type(K.secrets) ~= "table" then return out end
        for _, sid in ipairs(type(K.order) == "table" and K.order or {}) do
            if #out >= limit then break end
            local s = K.secrets[sid]
            if type(s) == "table" and type(s.t) == "string" and s.t ~= "" and s.v ~= "crown" and s.v ~= "routine" then
                local side = AI_Influence.KnowSide and AI_Influence.KnowSide(sid, s) or tostring(s.side or "player")
                local needRank = (s.v == "strategic") and 3 or 2
                local reach = AI_Influence.KnowReachable and AI_Influence.KnowReachable(s.k, "player") or (type(s.k) == "table" and s.k or {})
                local holderOk = #reach > 0
                if holderOk and isNpcToken then
                    holderOk = false
                    for _, tk in ipairs(reach) do if tk == vtok then holderOk = true; break end end
                end
                local edom = fhsPlayerDom(s.t)
                if side == "player" and rank >= needRank and holderOk and fhsDomOk(vdom, edom) then
                    push({
                        sid = "know:" .. tostring(sid),
                        skey = tostring(sid),
                        tt = tostring(s.t),
                        src = "player",
                        other = "",
                        vis = (s.v == "strategic") and "secret-strategic" or "secret-terms",
                        ap = edom,
                        org = "player",
                        cred = 90,
                        d = tonumber(s.d) or 0,
                    })
                end
            end
        end
        return out
    end

    local pic = type(AI_Influence._strat) == "table" and AI_Influence._strat[vfac] or nil
    local st = type(AI_Influence._stratSt) == "table" and AI_Influence._stratSt or nil
    local econ = type(AI_Influence._econ) == "table" and AI_Influence._econ or nil
    local realmName = (type(pic) == "table" and type(pic.name) == "string" and pic.name ~= "") and pic.name or fhsName(vfac)

    -- 1. High-tier strategic military / political secrets (war goals, active fronts, fleet order-of-battle)
    if rank >= 3 then
        local goals = (st and type(st.goals) == "table" and type(st.goals[vfac]) == "table") and st.goals[vfac] or nil
        if goals and (fhsDomOk(vdom, "military") or fhsDomOk(vdom, "political")) then
            local gkeys = {}
            for enemy in pairs(goals) do gkeys[#gkeys + 1] = tostring(enemy) end
            table.sort(gkeys)
            local gAp = fhsDomOk(vdom, "military") and "military" or "political"
            for _, enemy in ipairs(gkeys) do
                local g = goals[enemy]
                if type(g) == "table" and type(g.sector) == "string" and g.sector ~= "" then
                    local rawT = tonumber(g.observedAt) or tonumber(g.t) or 0
                    local od = math.floor(math.max(0, rawT) / 3600)
                    push({
                        sid = "fhs:goal:" .. vfac .. ":" .. enemy .. ":" .. g.sector .. ":" .. od,
                        skey = "fhs:goal:" .. vfac .. ":" .. enemy,
                        tt = realmName .. " council war goal against " .. fhsName(enemy) .. ": take or hold " .. g.sector .. ".",
                        src = vfac, other = enemy, vis = "secret-strategic", ap = gAp, org = vfac, cred = 90, d = od,
                    })
                end
            end
        end
        local flist = (AI_Influence._fronts and type(AI_Influence._fronts.list) == "table") and AI_Influence._fronts.list or nil
        if flist and fhsDomOk(vdom, "military") then
            for i = #flist, 1, -1 do
                local e = flist[i]
                if type(e) == "table" and (e.a == vfac or e.b == vfac) and tostring(e.sec or "") ~= "" then
                    local foe = (e.a == vfac) and tostring(e.b or "") or tostring(e.a or "")
                    local od = math.floor(math.max(0, tonumber(e.lt or e.t) or 0) / 3600)
                    push({
                        sid = "fhs:front:" .. vfac .. ":" .. foe .. ":" .. tostring(e.sec) .. ":" .. od,
                        skey = "fhs:front:" .. vfac .. ":" .. foe,
                        tt = realmName .. " active war front against " .. fhsName(foe) .. " centered on " .. tostring(e.sec) .. ".",
                        src = vfac, other = foe, vis = "secret-strategic", ap = "military", org = vfac, cred = 85, d = od,
                    })
                end
            end
        end
        if type(pic) == "table" and tonumber(pic.fc) and fhsDomOk(vdom, "military") then
            local fcBand = math.floor(math.max(0, tonumber(pic.fc)) / 5) * 5
            local wcount = type(pic.wars) == "table" and #pic.wars or 0
            push({
                sid = "fhs:oob:" .. vfac .. ":fc" .. fcBand .. ":w" .. wcount,
                skey = "fhs:oob:" .. vfac,
                tt = realmName .. " naval order of battle: about " .. math.max(1, fcBand) .. "+ combat hulls across "
                    .. tostring(pic.sec or "?") .. " sector(s)" .. (wcount > 0 and (" in " .. wcount .. " active war(s)") or "") .. ".",
                src = vfac, other = "", vis = "secret-strategic", ap = "military", org = vfac, cred = 85, d = 0,
            })
        end
    end

    -- 2. Med+ insider terms & posture (trade pacts, standing sanctions/warnings, shortages, treasury band, yard/attrition posture)
    local ttList = (AI_Influence._tradeTalks and type(AI_Influence._tradeTalks.list) == "table") and AI_Influence._tradeTalks.list or nil
    if ttList and (fhsDomOk(vdom, "economic") or fhsDomOk(vdom, "political")) then
        local tAp = fhsDomOk(vdom, "economic") and "economic" or "political"
        for i = #ttList, 1, -1 do
            local r = ttList[i]
            if type(r) == "table" and (r.a == vfac or r.b == vfac)
                and (r.state == "signed" or r.state == "delivering" or r.state == "offered" or r.state == "countered") then
                local other = (r.a == vfac) and tostring(r.b or "") or tostring(r.a or "")
                local od = math.floor(math.max(0, tonumber(r.d) or 0))
                push({
                    sid = "fhs:tp:" .. tostring(r.id) .. ":" .. tostring(r.state),
                    skey = "fhs:tp:" .. tostring(r.id),
                    tt = fhsName(r.a) .. " and " .. fhsName(r.b) .. " hold a " .. tostring(r.state) .. " trade pact for "
                        .. tostring(r.qty or "?") .. " " .. tostring(r.ware or "wares") .. " at " .. tostring(r.price or "?") .. " Cr.",
                    src = vfac, other = other, vis = "secret-terms", ap = tAp, org = vfac, cred = 85, d = od,
                })
            end
        end
    end

    if econ and AI_Influence.ECON and AI_Influence.ECON.ON ~= false and (fhsDomOk(vdom, "political") or fhsDomOk(vdom, "economic")) then
        local eAp = fhsDomOk(vdom, "political") and "political" or "economic"
        local skeys = {}
        for k, r in pairs(type(econ.sanc) == "table" and econ.sanc or {}) do
            if type(r) == "table" and (r.by == vfac or r.on == vfac) then skeys[#skeys + 1] = tostring(k) end
        end
        table.sort(skeys)
        for _, k in ipairs(skeys) do
            local r = econ.sanc[k]
            local other = (r.by == vfac) and tostring(r.on or "") or tostring(r.by or "")
            local od = math.floor(math.max(0, tonumber(r.t) or 0) / 3600)
            push({
                sid = "fhs:sanc:" .. k .. ":t" .. tostring(r.tier or 1) .. ":" .. od,
                skey = "fhs:sanc:" .. k,
                tt = fhsName(r.by) .. " enforces tier-" .. tostring(r.tier or 1) .. " economic sanction against " .. fhsName(r.on)
                    .. (r.demand and (" (demand: " .. tostring(r.demand):gsub("_", " ") .. ")") or "") .. ".",
                src = vfac, other = other, vis = "secret-terms", ap = eAp, org = vfac, cred = 85, d = od,
            })
        end
        local wpairs = {}
        for by, tbl in pairs(type(econ.warn) == "table" and econ.warn or {}) do
            if type(tbl) == "table" then
                for on, w in pairs(tbl) do
                    if type(w) == "table" and (by == vfac or on == vfac) then
                        wpairs[#wpairs + 1] = { by = tostring(by), on = tostring(on), w = w }
                    end
                end
            end
        end
        table.sort(wpairs, function(a, b) return (a.by .. ">" .. a.on) < (b.by .. ">" .. b.on) end)
        for _, wp in ipairs(wpairs) do
            local other = (wp.by == vfac) and wp.on or wp.by
            local od = math.floor(math.max(0, tonumber(wp.w.t) or 0) / 3600)
            push({
                sid = "fhs:warn:" .. wp.by .. ">" .. wp.on .. ":" .. od,
                skey = "fhs:warn:" .. wp.by .. ">" .. wp.on,
                tt = fhsName(wp.by) .. " holds a standing council sanction warning against " .. fhsName(wp.on)
                    .. (wp.w.demand and (" demanding " .. tostring(wp.w.demand):gsub("_", " ")) or "") .. ".",
                src = vfac, other = other, vis = "secret-terms", ap = eAp, org = vfac, cred = 80, d = od,
            })
        end
    end

    if type(pic) == "table" and fhsDomOk(vdom, "economic") then
        local sh = tonumber(pic.short) or 0
        if sh > 0 then
            push({
                sid = "fhs:short:" .. vfac .. ":" .. math.floor(sh),
                skey = "fhs:short:" .. vfac,
                tt = realmName .. " station supply strain: " .. math.floor(sh) .. " station(s) stalled out of energy cells"
                    .. (pic.stations and (" across " .. math.floor(pic.stations) .. " stations") or "") .. ".",
                src = vfac, other = "", vis = "secret-terms", ap = "economic", org = vfac, cred = 80, d = 0,
            })
        end
        local ent = (AI_Influence.TREASURY_ENABLED ~= false and AI_Influence._treasL and type(AI_Influence._treasL.fac) == "table")
            and AI_Influence._treasL.fac[vfac] or nil
        if type(ent) == "table" and ent.r ~= nil and AI_Influence.TreasuryPower then
            local power, inc, desp = AI_Influence.TreasuryPower(pic, AI_Influence._strat, ent)
            if power then
                local bandM = math.floor(math.max(0, power) / 1000000)
                push({
                    sid = "fhs:treas:" .. vfac .. ":" .. bandM .. (desp and ":desp" or ""),
                    skey = "fhs:treas:" .. vfac,
                    tt = realmName .. " treasury reserve assessment: about " .. bandM .. "M Cr spendable"
                        .. (inc and (" (income ~" .. math.floor(inc / 1000) .. "k Cr/h" .. (desp and ", war-strained" or "") .. ")") or "") .. ".",
                    src = vfac, other = "", vis = "secret-terms", ap = "economic", org = vfac, cred = 80, d = 0,
                })
            end
        end
    end

    if type(pic) == "table" and fhsDomOk(vdom, "military") and (pic.yards ~= nil or pic.wharfs ~= nil or (type(pic.wars) == "table" and #pic.wars > 0)) then
        local y = math.floor(tonumber(pic.yards) or 0)
        local w = math.floor(tonumber(pic.wharfs) or 0)
        local w1 = (type(pic.wars) == "table" and pic.wars[1]) or nil
        local lossBand = (w1 and tonumber(w1.myLoss)) and (math.floor(tonumber(w1.myLoss) / 5) * 5) or 0
        local foeTxt = (w1 and w1.enemy) and ("; ~" .. lossBand .. "+ combat hulls lost in fighting during the " .. fhsName(w1.enemy) .. " war") or ""
        push({
            sid = "fhs:yards:" .. vfac .. ":y" .. y .. ":w" .. w .. ":l" .. lossBand,
            skey = "fhs:yards:" .. vfac,
            tt = realmName .. " naval logistics: " .. y .. " shipyard(s) and " .. w .. " wharf(s) operational" .. foeTxt .. ".",
            src = vfac, other = (w1 and tostring(w1.enemy or "")) or "", vis = "secret-terms", ap = "military", org = vfac, cred = 80, d = 0,
        })
    end

    return out
end

-- pure: one tick over the registry -> harvest {owner, entry}, exposures, placed (always empty: nothing is placed here any more),
-- ev = { reads = { {ef, mode} }, home = { ... }, closed = { ... } }.
-- #882 slice B NOTHING AUTOMATIC (Ken: "the other NPC factions should DECIDE to ... conduct espionage"). An agent exists only
-- because its owner decided to place it (aic_spydecide.lua SpyPlace) and does only what its orders say. Its term runs out: it
-- stops and waits for its owner's word; a term the owner chose ends at home 12 h later if nobody renews it. The placement on the
-- engine's hot pairs and the recall when a pair stopped being at odds are gone (#551b/#551c).
function AI_Influence.AiEspTick(card, evts, day, held, hot)
    card.agents = (type(card.agents) == "table") and card.agents or {}
    card.heat = (type(card.heat) == "table") and card.heat or {}
    held = held or AI_Influence.HeldSecrets
    local harvest, exposed, placed = {}, {}, {}
    local ev = { reads = {}, home = {}, closed = {} }
    local CF = AI_Influence.SPYDEC_CFG or {}
    local overH, readH, trailH = tonumber(CF.overH) or 12, tonumber(CF.playerReadH) or 6, tonumber(CF.burnH) or 168
    -- heat cools
    for f, h in pairs(card.heat) do
        local v = math.max(0, (tonumber(h) or 0) - HEAT_DECAY)
        card.heat[f] = (v > 0) and v or nil
    end
    local keep = {}
    for _, a in ipairs(card.agents) do
        -- #882b an agent placed before orders were kept waits for its owner's word: no work, no cover contest (a case officer can
        -- still run it down). Its old risk starts below the lines (#882a).
        if a.dec == nil then
            a.dec, a.ord, a.needs, a.migHr, a.v = "legacy", { k = "AWAIT" }, "orders", day, 2
            -- a term like any other (2 days): nobody chose to keep him there, so unless his owner tasks him he comes home -
            -- never holding the galaxy's agent slots forever (#882b review)
            a.untilHr = day + ((AI_Influence.SPYDEC_CFG and AI_Influence.SPYDEC_CFG.defHours) or 48)
            a.exp = tonumber(a.exp) or math.min((AI_Influence.SPY_EXPOSED_AT or 8) / 2 - 1, math.floor((tonumber(a.risk) or 5) / 12))
            log("AIC AIESP MIGRATED " .. tostring(a.id) .. " - it waits for its owner's orders")
        end
        local ord = (type(a.ord) == "table") and a.ord or { k = "AWAIT" }
        a.ord = ord
        local tier = (AI_Influence.ClearanceExternalTier and AI_Influence.ClearanceExternalTier(a, day)) or AI_Influence.AiAgentTier(a.placed, day)
        -- #882 slice A: every agent has a name, a cover and a character (a paper trail - Ken: "named verbatim in discourse")
        if AI_Influence.SpyIdentity then AI_Influence.SpyIdentity(a) end
        local pf = type(card.poi) == "table" and card.poi[a.id] or nil
        if pf and not pf.nm and a.name then   -- a file opened before #882: the old APPROACHED comm named his employer, so it stays known
            pf.nm, pf.cover, pf.att = tostring(a.name), a.cover, true
        end
        local stay = true
        if a.gone then
            -- a TRAIL (he left, but turned the commander's officers or is on his file): only a pursuing case officer can still run
            -- him down. After a week it goes cold - the commander's people are told the person has not been seen for days.
            if day - (tonumber(a.gone) or day) >= trailH then
                stay = false
                if pf and pf.st ~= "caught" and pf.st ~= "withdrawn" then ev.closed[#ev.closed + 1] = { id = a.id, name = a.name, cover = a.cover } end
                if AI_Influence.CiNoteWithdrawn then AI_Influence.CiNoteWithdrawn(card, a) end
                log("AIC AIESP trail cold: " .. tostring(a.name or a.id) .. " (" .. tostring(a.owner) .. ")")
            end
        else
            if tonumber(a.untilHr) and day >= a.untilHr and not a.over then
                a.over, a.needs = day, "term up"
                log("AIC AIESP term up: " .. tostring(a.name or a.id) .. " (" .. tostring(a.owner) .. " inside " .. tostring(a.target) .. ") - he waits for his owner's word")
            end
            if a.over and (a.home or day >= a.over + overH) then
                ev.home[#ev.home + 1] = { id = a.id, owner = a.owner, target = a.target, name = a.name, why = a.home and "not renewed" or "term served" }
                a.home = nil
                -- a TRAIL only where the commander's people have a FILE on him (a pursuing case officer can still run him down); the
                -- officers he turned surface when any agent of his service is exposed (KnowAgentExposed reads the breach index)
                local trail = pf and pf.st ~= "caught" and pf.st ~= "withdrawn"
                log("AIC AIESP HOME " .. tostring(a.name or a.id) .. " (" .. tostring(a.owner) .. " from " .. tostring(a.target) .. ")" .. (trail and " - a trail stays" or ""))
                if trail then a.gone, a.needs = day, nil
                else
                    stay = false
                    if AI_Influence.CiNoteWithdrawn then AI_Influence.CiNoteWithdrawn(card, a) end
                end
            end
        end
        -- his ORDERS are his work (FIND/TURN approaches and the FILE read run in the pass; COLLECT here)
        local got, freshGot = {}, {}
        if stay and not a.clearCaught and not a.gone and not a.over and ord.k == "COLLECT" then
            got = held and held(evts, { faction_id = a.target, domain = tostring(ord.dom or "military"), tier = tier }, 3) or {}
            if a.target == "player" and day - (tonumber(a.readHr) or -1e9) >= readH then
                a.readHr = day
                ev.reads[#ev.reads + 1] = { ef = a.owner, mode = (ord.dom == "economic") and 3 or 1 }   -- a reading is work too
            end
        end
        a.filed = (type(a.filed) == "table") and a.filed or {}
        for _, s in ipairs(got) do
            local okKey = AI_Influence.AiEspObsKey and AI_Influence.AiEspObsKey(s) or ""
            if okKey == "" or a.filed[okKey] == nil then
                if okKey ~= "" then a.filed[okKey] = day end
                freshGot[#freshGot + 1] = s
                harvest[#harvest + 1] = { owner = a.owner, agent = tostring(a.name or a.id or "?"), entry = { sid = s.sid, skey = s.skey, tt = s.tt, d = day, src = a.target,
                    srcNpc = "aiagent:" .. a.owner .. "@" .. a.target, cred = 60, org = a.owner, tier = tier,
                    how = "agent", dom = tostring(s.ap or "") } }
            end
        end
        local fk = {}
        for k, v in pairs(a.filed) do fk[#fk + 1] = { k = k, d = tonumber(v) or 0 } end
        if #fk > FILED_MAX then
            table.sort(fk, function(x, y) return x.d < y.d end)
            for i = 1, #fk - FILED_MAX do a.filed[fk[i].k] = nil end
        end
        a.n = (tonumber(a.n) or 0) + #freshGot
        if stay then
            -- #882 slice A: COVER IS A CONTEST (Ken: "their cover is slowly blown unless they're good agents"). Each hour the agent's
            -- guile meets the host's keenest eye; what he did (gathered, read, approached) is what exposes him. A good agent's cover
            -- can even deepen; a careless one thins fast. A case officer who pursues him adds his own catch contest (#874's case).
            local exp, why = tonumber(a.exp) or 0, ""
            -- one contest an hour: this pass runs every 10 minutes and its dice are seeded by the hour, so without the guard the
            -- same result would land six times (a careless agent's FAIL = +12 in his first hour)
            local fresh = tostring(a.coverHr) ~= tostring(day)
            a.coverHr = day
            local waiting = a.gone or (a.dec == "legacy" and ord.k == "AWAIT")
            if a.clearCaught then
                exp = math.max(exp, AI_Influence.SPY_EXPOSED_AT or 8)
                why = "host screening"
            elseif not fresh then
                why = "already contested this hour"
            else
                if waiting then
                    why = a.gone and "gone - a trail" or "awaiting orders"
                elseif AI_Influence.SpyCoverTick and type(a.tr) == "table" then
                    -- a term that is up: his cover story is lapsing (-5)
                    local dc, r = AI_Influence.SpyCoverTick(a, AI_Influence.SpyWatcher(card, a), a.id .. "|" .. tostring(day), #freshGot > 0 or (tonumber(a.worked) or -99) >= day - 1 or a.readHr == day, tier == "high", a.over and -5 or 0)
                    exp = exp + dc
                    why = "cover " .. r.tier .. " (" .. r.chance .. "%)"
                else
                    exp = exp + ((#got > 0 or a.readHr == day) and 1 or 0)
                end
                local p = type(card.poi) == "table" and card.poi[a.id] or nil
                if p and p.st == "pursued" and AI_Influence.SpyCatch and type(a.tr) == "table" then
                    if type(p.case) == "table" and p.case.sab then exp = exp - 1; why = why .. ", the case officer warns him off"
                    else
                        local add, cr = AI_Influence.SpyCatch(type(p.case) == "table" and p.case.q or 0.3, a, a.id .. "|catch|" .. tostring(day))
                        exp = exp + add
                        why = why .. ", pursued " .. cr.tier
                        if cr.tier == "EXCEPTIONAL" and not p.att then p.att = true; why = why .. " - his employer established" end
                    end
                end
            end
            a.exp = math.max(0, math.min(12, exp))
            a.risk = a.exp * 10   -- shown where the old risk was
            -- 2026-10-27: the hourly contest left no line unless the agent was burned, so it could not be proven in game
            if fresh and not waiting then
                log("AIC AIESP cover " .. tostring(a.name or a.id) .. " (" .. tostring(a.owner) .. ") inside " .. tostring(a.target) .. ": " .. why
                    .. ", exposure " .. tostring(a.exp))
            end
            -- an agent cannot be burned on the tick it is placed, before it has done anything (#551b, gate catch)
            if tostring(a.placed) ~= tostring(day) and a.exp >= (AI_Influence.SPY_EXPOSED_AT or 8) then
                exposed[#exposed + 1] = { id = a.id, owner = a.owner, target = a.target, n = a.n, turned = a.turned, gave = a.gave, turnedAll = a.turnedAll,
                                          name = a.name, cover = a.cover, female = a.female, gone = a.gone, worldAccess = a.worldAccess }   -- #715 who it had turned, #720 what he gave up
                card.heat[a.target] = math.min(60, (tonumber(card.heat[a.target]) or 0) + (tonumber(AI_Influence.AIESP.HEAT_BURN) or HEAT_BURN))   -- SETTINGS: read at use
                log("AIC AIESP agent EXPOSED: " .. tostring(a.name or a.id) .. " (" .. a.owner .. ") inside " .. a.target .. " (exposure " .. a.exp .. ", " .. why .. ") - "
                    .. a.target .. " tightens up, heat " .. card.heat[a.target])
            else
                keep[#keep + 1] = a
            end
        end
    end
    card.agents = keep
    return harvest, exposed, placed, ev
end

-- #717 (GH #44 NK3b, Ken: "even an ally knowing about this stuff could be bad, because the ally might have poor
-- security") an agent that has RISEN inside its host reads what the host's own intelligence holds ABOUT THE PLAYER, and
-- passes it on second-hand: credibility drops (max 50), and it is marked as leaked from the host. One item per tick, never
-- the same item twice to the same owner, never the owner's own items. Pure: -> entry or nil.
function AI_Influence.AiEspLedgerLeak(agent, hostLedger, ownerLedger, day)
    if type(agent) ~= "table" or agent.target == "player" then return nil end
    if ((AI_Influence.ClearanceExternalTier and AI_Influence.ClearanceExternalTier(agent, day)) or AI_Influence.AiAgentTier(agent.placed, day)) ~= "high" or agent.clearCaught then return nil end
    local have = {}
    for _, e in ipairs(type(ownerLedger) == "table" and ownerLedger or {}) do have[tostring(e.skey or e.sid or "")] = true end
    for _, e in ipairs(type(hostLedger) == "table" and hostLedger or {}) do
        local key = tostring(e.skey or e.sid or "")
        if tostring(e.src or "") == "player" and key ~= "" and not have[key] then
            -- #884 m5 passed on second-hand, the item keeps its own hour (a turned officer's old order leaked on read "0 h old" again)
            return { sid = "leak:" .. key .. ":" .. tostring(agent.owner), skey = key, tt = e.tt, d = tonumber(e.d) or day, src = "player",
                     srcNpc = "aiagent:" .. tostring(agent.owner) .. "@" .. tostring(agent.target),
                     cred = math.min(50, math.max(10, (tonumber(e.cred) or 50) - 20)), org = agent.owner, tier = "high",
                     how = "leaked from " .. tostring(agent.target) .. "'s intelligence", dom = tostring(e.dom or "") }
        end
    end
    return nil
end

-- #553 s8f COUNTER-INTEL AS A PRODUCT: an agent's existence is itself a secret, held by insiders of the faction that placed
-- it (HeldSecrets grants a party's insiders) - so the player's own agents, or a bribed officer, can surface it.
-- #882b OWNER-ONLY: no bf - the target's own people could otherwise read who spies on them (and the commander's officers, whose
-- employer counter-intelligence has not established)
function AI_Influence.AgentSecret(owner, target, name)
    name = name or tostring
    return { vis = "secret-strategic", ap = "political", af = owner,
             tt = name(owner) .. " is running an agent inside " .. name(target) }
end

-- #553 s8g the faction is on alert - its own people know it (prompt line for its officers; "" when calm)
function AI_Influence.OnAlertLine(fac)
    local h = tonumber(AI_Influence._ciHeat and AI_Influence._ciHeat[tostring(fac or "")]) or 0
    if h <= 0 then return "" end
    return "\nYOUR FACTION IS ON ALERT: its counter-intelligence recently exposed a foreign agent, and security is tight"
        .. " - you are wary of questions about your faction's plans."
end

-- s8d: what EspionageTick adds to a player agent's risk inside `fac`
function AI_Influence.CounterIntelHeat(fac)
    return math.floor((tonumber(AI_Influence._ciHeat[tostring(fac or "")]) or 0) / 5)
end

-- #565 GH #16 s8e THE INTEL MARKET. Factions now keep their own ledgers (#550-#552), so what the player's intelligence
-- is worth to a buyer depends on who ALREADY KNOWS it: the buyer itself (worth nothing - "we have this"), or other
-- factions (worth less - it is out there). The favour a sale earns is the price (MD On_espionage_broker).
AI_Influence.MARKET = { BASE = 0.04, MIN = 0.01,
                        ON = true }   -- SETTINGS (aic_tune.lua): OFF = one fixed price, whoever already knows it (before #565)

-- pure: the factions whose own ledger holds this item (content identity: skey, else sid)
function AI_Influence.IntelKnownBy(key, ledgers)
    local out = {}
    key = tostring(key or "")
    if key == "" then return out end
    for fac, led in pairs(ledgers or {}) do
        if type(led) == "table" then
            for _, s in ipairs(led) do
                if type(s) == "table" and tostring(s.skey or s.sid or "") == key then out[#out + 1] = tostring(fac) break end
            end
        end
    end
    table.sort(out)
    return out
end

-- pure: the favour a sale to `buyer` is worth, and why. 0 = the buyer already knows it.
function AI_Influence.IntelMarketValue(sec, buyer, ledgers)
    local M = AI_Influence.MARKET
    if M.ON == false then return M.BASE, "a fixed price (the intel market is off)" end
    if not ledgers and AI_Influence.FacLedgerEnsure then pcall(AI_Influence.FacLedgerEnsure, true) end
    local key = tostring(type(sec) == "table" and (sec.skey or sec.sid) or "")
    local knowers = AI_Influence.IntelKnownBy(key, ledgers or AI_Influence._facLedger or {})
    local others = {}
    for _, f in ipairs(knowers) do
        if f == tostring(buyer or "") then return 0, tostring(buyer) .. " already knows this" end
        others[#others + 1] = f
    end
    if #others == 0 then return M.BASE, "fresh - nobody else has it" end
    return math.max(M.MIN, M.BASE / (1 + #others)), "already known to " .. table.concat(others, ", ") .. " - worth less"
end

-- the ledgers live in save cards; after a UI reload or game load the in-memory mirror is empty until the next harvest,
-- so the market (and every faction picture) would read "nobody knows anything". Load them once per session.
local LEDGER_FACS = { "argon", "antigone", "alliance", "hatikvah", "teladi", "ministry", "paranid", "holyorder", "split",
                      "freesplit", "fallensplit", "boron", "terran", "pioneers", "scaleplate", "buccaneers", "court", "yaki" }
local ensureTicks = 0
function AI_Influence.FacLedgerEnsure(immediate)
    if AI_Influence._facLedgerHydrated or not AI_Influence.LoadCard then return end
    if not immediate then
        ensureTicks = ensureTicks + 1
        if ensureTicks < 180 then return end
    end
    AI_Influence._facLedgerHydrated = true
    AI_Influence._facLedger = AI_Influence._facLedger or {}
    -- #883 every faction the game knows by name, not only the list above (factions at war were missed after a load)
    local facs, seen = {}, {}
    for _, f in ipairs(LEDGER_FACS) do if not seen[f] then seen[f] = true; facs[#facs + 1] = f end end
    for f in pairs(AI_Influence._facNames or {}) do
        if not seen[f] and f ~= "player" and f ~= "xenon" and f ~= "khaak" then seen[f] = true; facs[#facs + 1] = f end
    end
    for _, f in ipairs(facs) do
        AI_Influence.LoadCard("facintel_" .. f, function(card)
            if type(card) == "table" and type(card.secrets) == "table" and #card.secrets > 0 and not AI_Influence._facLedger[f] then
                AI_Influence._facLedger[f] = card.secrets
                log("AIC LEDGER hydrated " .. f .. ": " .. #card.secrets .. " item(s)")
            end
        end)
    end
end

local function gameDayNow()
    return (AI_Influence.GameDay and AI_Influence.GameDay()) or 0   -- #762 the one game clock (aic_uix)
end

function AI_Influence.AiEspionagePass()
    if AI_Influence.ESPIONAGE_ENABLED == false then return end
    if not (AI_Influence.LoadCard and AI_Influence.StoreCard) then return end
    if not AI_Influence._facLedgerHydrated and AI_Influence.FacLedgerEnsure then pcall(AI_Influence.FacLedgerEnsure, true) end
    local evts = AI_Influence._worldEvents or {}
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or gameDayNow()
    -- #883 one serialized read-modify-write (WithCard stores it): agentPersist's own WithCard writes queue behind this pass
    AI_Influence.WithCard(TOKEN, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        -- #559b the engine's picture survives a reload: _hotPairs lives in memory and is nil until the next newscast
        -- (up to 15 min after any UI reload or game load) - live, three ticks in a row placed nobody. Keep the last one.
        local hot = AI_Influence.AiEspHot(card, AI_Influence._hotPairs)
        local harvest, exposed, _placed, ev = AI_Influence.AiEspTick(card, evts, day, nil, hot)
        local nm = function(f) return tostring(AI_Influence.FactionName and AI_Influence.FactionName(f) or f) end
        for _, h in ipairs(harvest) do
            pcall(AI_Influence.RecordIntel, h.entry, h.owner)
            local e = h.entry or {}
            local sk = tostring(e.skey or e.sid or "")
            local kind = sk:find("^fhs:goal:") and "council goal"
                or sk:find("^fhs:front:") and "war front"
                or sk:find("^fhs:oob:") and "order of battle"
                or sk:find("^fhs:tp:") and "trade pact"
                or sk:find("^fhs:sanc:") and "sanction"
                or sk:find("^fhs:warn:") and "sanction warning"
                or sk:find("^fhs:short:") and "supply shortage"
                or sk:find("^fhs:treas:") and "treasury"
                or sk:find("^fhs:yards:") and "naval yards"
                or sk:find("^know:") and "player secret"
                or (tostring(e.dom or "") ~= "" and ("event/" .. tostring(e.dom)) or "secret")
            log("AIC AIESP collected: " .. tostring(h.agent or "?") .. " (" .. tostring(h.owner) .. " from " .. tostring(e.src or "?")
                .. ") [" .. kind .. "] " .. tostring(e.tt or ""):sub(1, 140))
        end
        local function working(a, k) return type(a.ord) == "table" and a.ord.k == k and not a.over and not a.gone end
        -- #715 NK2 an agent working the PLAYER goes after the people who actually know things - #882b only when his orders say so
        -- (FIND: whoever knows the most; TURN: the one officer his owner named)
        for _, a in ipairs(card.agents or {}) do
            if a.target == "player" and (working(a, "FIND") or working(a, "TURN")) and AI_Influence.KnowAgentWork then pcall(AI_Influence.KnowAgentWork, a, day, nm) end
        end
        -- CODEX DEC-118 H2: existing turned officers and held access feed their employer; no new agent or roll.
        if AI_Influence.KnowWorldAgentWork then
            for _, a in ipairs(card.agents or {}) do pcall(AI_Influence.KnowWorldAgentWork, a, day) end
        end
        -- #717 NK3b a risen agent inside ANOTHER faction reads what its host knows about the player (allies are a leak path) -
        -- #882b only under the order to read it (FILE): collecting on Teladi is not a decision to spy on the commander
        local FL = AI_Influence._facLedger or {}
        for _, a in ipairs(card.agents or {}) do
            local lk = working(a, "FILE") and AI_Influence.AiEspLedgerLeak(a, FL[a.target], FL[a.owner], day) or nil
            if lk then
                a.worked = day
                pcall(AI_Influence.RecordIntel, lk, a.owner)
                log("AIC AIESP LEAK: " .. tostring(a.owner) .. "'s agent inside " .. tostring(a.target) .. " passed on what " .. tostring(a.target)
                    .. " knew about the player: " .. tostring(lk.tt):sub(1, 100) .. " (cred " .. lk.cred .. ")")
            end
        end
        -- #882b an agent ordered to collect on the commander reads his live state (MD Esp_player_read: owner-only)
        for _, r in ipairs(ev and ev.reads or {}) do
            if AddUITriggeredEvent then pcall(function() AddUITriggeredEvent("ai_influence", "esp_player_read", { ef = tostring(r.ef), mode = tonumber(r.mode) or 1 }) end) end
        end
        -- #882b a person on the commander's file whose trail went cold: his people are told (the loss law - no silent vanishing)
        for _, c in ipairs(ev and ev.closed or {}) do
            if AddUITriggeredEvent then
                local ft = "FILE CLOSED - " .. tostring(c.name or "an agent")
                local fb = tostring(c.name or "The agent") .. ((c.cover and c.cover ~= "") and (", known as " .. tostring(c.cover)) or "")
                    .. ", has not been seen in the organisation for days. The file is marked withdrawn."
                -- CLAUDE VOICE-ALL V7 (AGENT-WAYS)
                if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(ft, fb, "normal", "", nil, nil, "Fleet Security")) then
                    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "FILE CLOSED - " .. tostring(c.name or "an agent"),
                        sender = "Fleet Security", priority = "normal", cmdid = "",
                        body = tostring(c.name or "The agent") .. ((c.cover and c.cover ~= "") and (", known as " .. tostring(c.cover)) or "")
                            .. ", has not been seen in the organisation for days. The file is marked withdrawn." }) end)
                end
            end
        end
        for _, hm in ipairs(ev and ev.home or {}) do
            if AI_Influence.SpyHomeNote then pcall(AI_Influence.SpyHomeNote, hm.owner, hm.name, hm.target, hm.why, day) end
        end
        for _, x in ipairs(exposed) do
            if AI_Influence.SpyBurnNote then pcall(AI_Influence.SpyBurnNote, x.owner, x.target, x.name, day) end   -- #882b reciprocity
            -- #559 an agent burned inside YOUR organisation is something you learn about
            if x.target == "player" and AddUITriggeredEvent then
                local pp = type(card.poi) == "table" and card.poi[x.id] or nil
                -- his employer is established by a case that ran him down - never by one a turned officer was burying
                local att = pp and (pp.att or ((pp.st == "pursued" or pp.st == "caught") and type(pp.case) == "table" and not pp.case.sab)) or false
                if pp and att then pp.att = true end
                local turned = (AI_Influence.KnowAgentExposed and AI_Influence.KnowAgentExposed(x, nm, att)) or ""   -- #715
                local ci = (AI_Influence.CiNoteExposed and AI_Influence.CiNoteExposed(card, x, day)) or ""   -- #874 the file closes
                -- #874b / #883 review: every officer it had turned - a turned case officer among them is revealed, not only the last
                local mole = ""
                local tlist = (type(x.turnedAll) == "table" and #x.turnedAll > 0 and x.turnedAll) or (x.turned and { { tk = x.turned } }) or {}
                for _, t in ipairs(tlist) do
                    if AI_Influence.CiCaseOfficerExposed then mole = mole .. (AI_Influence.CiCaseOfficerExposed(card, t.tk, x.id) or "") end
                end
                local who = tostring(x.name or "An agent")
                local whom = x.name and who or "the agent"
                local whose = att and (" " .. who .. " worked for " .. nm(x.owner) .. ".") or (" Who " .. whom .. " works for is not yet established - that is counter-intelligence's work.")
                pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
                    message = "Counter-intelligence: " .. who .. " was exposed inside your organisation." }) end)
                -- #883 the full report (who it turned, what leaked, the case) is a message the player keeps - it was a toast only
                local xt = "AGENT EXPOSED - " .. who
                local xb = who .. ((x.cover and x.cover ~= "") and (", known as " .. tostring(x.cover)) or "") .. ", was exposed inside your organisation."
                    .. whose .. turned .. mole .. ci .. ((AI_Influence.KnowWorldExposed and AI_Influence.KnowWorldExposed(x)) or "")
                -- CLAUDE VOICE-ALL V7 (AGENT-WAYS)
                if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(xt, xb, "high", "", nil, nil, "Fleet Security")) then
                    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "AGENT EXPOSED - " .. who,
                        sender = "Fleet Security", priority = "high", cmdid = "",
                        body = xb }) end) -- CODEX DEC-118 H2: the same facts reach either existing route.
                end
                log("AIC AIESP a " .. x.owner .. " agent was exposed inside the PLAYER's organisation - the player is told")
            end
            if AI_Influence.AddWorldEvent then
                AI_Influence._worldEvents = AI_Influence.AddWorldEvent(AI_Influence._worldEvents or {}, "security", x.target, x.owner, "",
                    day, { tt = ((x.target ~= "player" or (type(card.poi) == "table" and type(card.poi[x.id]) == "table" and card.poi[x.id].att))
                            and ("A " .. tostring(AI_Influence.FactionName and AI_Influence.FactionName(x.owner) or x.owner) .. " agent") or "An agent")
                        .. " was exposed inside " .. tostring(AI_Influence.FactionName and AI_Influence.FactionName(x.target) or x.target)
                        .. "; they are tightening security.", af = x.target, bf = x.owner })
                if AI_Influence.PersistWorldEvents then pcall(AI_Influence.PersistWorldEvents) end   -- #898 F3 a silent writer now saves
            end
            -- #898 E1 the exposure (a rolled contest: SEEN) is a dated harm against the host, by the agent's owner - kept in the
            -- grounds ledger, not in the 30-slot news list that forgot it inside its own window. One key with the migration's.
            if x.target ~= "player" and x.owner ~= "player" and AI_Influence.HarmRecord then
                pcall(AI_Influence.HarmRecord, { k = "spy_caught", by = x.owner, on = x.target, x = x.name and tostring(x.name) or nil, src = "lua:aiesp",
                    vs = 1, dk = "esp:" .. tostring(x.target) .. ":" .. tostring(x.owner) .. ":" .. tostring(day) })
            end
        end
        AI_Influence._ciHeat = card.heat or {}
        AI_Influence._ciPoi = card.poi or {}   -- #874 the INTEL tab's persons of interest
        -- #715b say WHO spies on whom: a zero approaches line must be explainable (is anyone working the player at all?)
        local pr = {}
        for _, a in ipairs(card.agents or {}) do
            pr[#pr + 1] = tostring(a.owner) .. ">" .. tostring(a.target) .. (a.turned and "*" or "") .. ":" .. tostring(type(a.ord) == "table" and a.ord.k or "?")
                .. (a.over and "(term up)" or "") .. (a.gone and "(trail)" or "")
        end
        log("AIC AIESP tick: " .. #(card.agents or {}) .. " agent(s) [" .. table.concat(pr, ", ") .. "], " .. #harvest .. " item(s) collected, " .. #exposed .. " exposed")
        AI_Influence._aiAgents = card.agents
        -- #882b the factions DECIDE: the ticker runs on this live card (its agents' terms and needs are this tick's)
        if AI_Influence.SpyDecideTick then
            local okT, errT = pcall(AI_Influence.SpyDecideTick, card, day, hot)
            if not okT then log("AIC SPYDEC tick error: " .. tostring(errT)) end
        end
    end)
end
-- #883 catching the PLAYER's agent puts the host on alert too (only agents burned by AI hosts raised heat)
function AI_Influence.AiEspHeatAdd(fac, n)
    fac = tostring(fac or "")
    if fac == "" or not AI_Influence.WithCard then return end
    AI_Influence.WithCard(TOKEN, function(card)
        card.heat = type(card.heat) == "table" and card.heat or {}
        card.heat[fac] = math.min(60, (tonumber(card.heat[fac]) or 0) + (tonumber(n) or tonumber(AI_Influence.AIESP.HEAT_BURN) or HEAT_BURN))
        AI_Influence._ciHeat = card.heat
        log("AIC AIESP " .. fac .. " caught the player's agent - counter-intelligence heat " .. card.heat[fac])
        if AI_Influence.SpyBurnNote then pcall(AI_Influence.SpyBurnNote, "player", fac, nil) end   -- #882b it remembers (reciprocity)
    end)
end

if RegisterEvent and not AI_Influence._aiEspWrapped then
    AI_Influence._aiEspWrapped = true
    local orig = AI_Influence.EspionageTick
    AI_Influence.EspionageTick = function(...)
        if orig then pcall(orig, ...) end
        if AI_Influence.ESPIONAGE_ENABLED ~= false then pcall(AI_Influence.AiEspionagePass) end   -- #883 "espionage off" means off
    end
end

log("aic_aiespionage.lua loaded")
