-- aic_honours.lua - #675 SPEC-675 H1: NAVAL HONOURS - the catalogue, the officer's service record, and the promotion gate.
--
-- Ken 2026-10-23: "you can't just have a guy go do a patrol mission and then suddenly he gets the highest award" and
-- "you shouldn't be able to promote a brand new officer with zero decorations to admiral ... there should be something
-- that gates an officer's eligibility for a certain position or a certain promotion". docs/SPEC-675-naval-honours.md.
--
-- H1 = the catalogue (US Navy precedence, space names), one seed-keyed service record per officer (card "aic_honours",
-- saved through MD like every card), the eligibility check for each rank, and the gate the conversation promotion path
-- uses. Awards are only ever written by evaluators fed from engine evidence (H2); this file invents nothing.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][HONOURS] " .. tostring(m)) end end

-- ---------------------------------------------------------------- the catalogue (precedence order = list order)
-- kind: personal | unit | campaign | insignia. Names are ours (SPEC-675 s1: structure from the US Navy, not its insignia).
AI_Influence.HONOURS = {
    { code = "star_void",     kind = "personal", name = "Star of the Void",            short = "Star of the Void" },
    { code = "fleet_cross",   kind = "personal", name = "Fleet Cross",                 short = "Fleet Cross" },
    { code = "dcm",           kind = "personal", name = "Distinguished Command Medal", short = "DCM" },
    { code = "silver_nova",   kind = "personal", name = "Silver Nova",                 short = "Silver Nova" },
    { code = "order_merit",   kind = "personal", name = "Order of Merit",              short = "Order of Merit", grades = { "Member", "Officer", "Commander" } },
    { code = "strike_cross",  kind = "personal", name = "Strike Cross",                short = "Strike Cross" },
    { code = "lifeline",      kind = "personal", name = "Lifeline Medal",              short = "Lifeline Medal" },
    { code = "bronze_comet",  kind = "personal", name = "Bronze Comet",                short = "Bronze Comet" },
    { code = "scar",          kind = "personal", name = "Scar Ribbon",                 short = "Scar Ribbon" },
    { code = "msm",           kind = "personal", name = "Meritorious Service Medal",   short = "MSM" },
    { code = "sortie",        kind = "personal", name = "Sortie Medal",                short = "Sortie Medal" },
    { code = "commendation",  kind = "personal", name = "Fleet Commendation",          short = "Fleet Commendation" },
    { code = "achievement",   kind = "personal", name = "Achievement Medal",           short = "Achievement Medal" },
    { code = "combat_action", kind = "personal", name = "Combat Action Ribbon",        short = "Combat Action Ribbon" },
    { code = "campaign",      kind = "campaign", name = "Campaign Medal",              short = "Campaign Medal" },
    { code = "expeditionary", kind = "campaign", name = "Expeditionary Medal",         short = "Expeditionary Medal" },
    { code = "deployment",    kind = "campaign", name = "Deep Space Deployment Ribbon", short = "Deployment Ribbon" },
    { code = "fleet_service", kind = "campaign", name = "Fleet Service Ribbon",        short = "Fleet Service Ribbon" },
    { code = "pin_void",      kind = "insignia", name = "Void Warfare Officer pin",    short = "Void Warfare pin" },
    { code = "pin_strike",    kind = "insignia", name = "Strike Wings",                short = "Strike Wings" },
    { code = "pin_recon",     kind = "insignia", name = "Deep Recon badge",            short = "Deep Recon badge" },
    { code = "pin_logistics", kind = "insignia", name = "Logistics Corps device",      short = "Logistics device" },
    { code = "cmd_space",     kind = "insignia", name = "Command in Space insignia",   short = "Command in Space" },
    { code = "cmd_station",   kind = "insignia", name = "Station Command insignia",    short = "Station Command" },
    { code = "flag_cmd",      kind = "insignia", name = "Flag Command star",           short = "Flag Command" },
}
local BY = {}
for i, h in ipairs(AI_Influence.HONOURS) do h.prec = i; BY[h.code] = h end

-- #728 THE HONOURS GUIDE (Ken: "an honours and awards tab in the doctrine next to rank ... every honour, award, medal
-- that our mod can distribute, along with the description of their requirements"). `f` and `req` are SPEC-675's;
-- HONOURS_LIVE says which ones the fleet actually awards today - the page says so for each, never implying the rest are
-- earnable.
AI_Influence.HONOURS_INFO = {
    star_void     = { f = "Conspicuous gallantry at the risk of life, above and beyond the call of duty.", by = "the Fleet, from the battle record",
                      req = "In a named battle, their own ship destroyed an enemy L or XL while the hostile force outweighed their side at least 2 to 1; they came through below 25% hull; the fleet won. Once in a career. (The force balance is every ship in the sector at the battle's start, weighed by hull class.)" },
    fleet_cross   = { f = "Extraordinary heroism in combat.", by = "the Fleet, from the battle record",
                      req = "In a named battle the fleet won, their ship destroyed at least one capital ship (L or XL) and came through below 50% hull." },
    dcm           = { f = "Exceptionally meritorious service in a duty of great responsibility.", by = "the Fleet, from their service record",
                      req = "Holds a flag billet (Commodore or higher) and has held it for at least 7 days, with at least 2 operations completed under their command." },
    silver_nova   = { f = "Gallantry in action.", by = "the Fleet, from the battle record",
                      req = "In a named battle, their ship destroyed at least 3 capital ships (L or XL) and came through below 50% hull." },
    order_merit   = { f = "Exceptionally meritorious conduct in outstanding service.", by = "the Fleet, from their service record",
                      req = "Holds a Captain's billet or higher: Member after 5 days in it with 3 operations completed; Officer after 10 days and 6 operations; Commander after 15 days and 9 operations." },
    strike_cross  = { f = "Heroism or extraordinary achievement in flight.", by = "the Fleet, from the battle record",
                      req = "An S or M pilot who, in one named battle, destroyed at least 2 capital ships (L or XL) while the fleet was outnumbered." },
    lifeline      = { f = "Heroism not involving the enemy.", by = "a Captain or higher",
                      req = "Brought an escort, supply or delivery run to its end with hostile ships in the sector, and came through. One a day at most." },
    bronze_comet  = { f = "Heroic or meritorious achievement in combat operations (V for valour).", by = "the Fleet, from the battle record",
                      req = "In a named battle the fleet won, their ship destroyed at least one capital ship (L or XL)." },
    scar          = { f = "Wounded by enemy action.", by = "automatic",
                      req = "Survived the loss of their ship to the enemy. Only when the engine records their survival - never assumed." },
    msm           = { f = "Outstanding non-combat achievement or service - the path for traders, miners and governors.", by = "the Fleet, from their service record",
                      req = "5 or more trade, mining or supply runs completed under their command (orders run to their end - a cancelled or failed run does not count)." },
    sortie        = { f = "Meritorious achievement in flight.", by = "automatic",
                      req = "An S or M pilot: a numeral for every 5 battles flown aboard their ship." },
    commendation  = { f = "Meritorious service or achievement (V when the deeds were in combat).", by = "their superior",
                      req = "Their superior commends them for a recorded deed - in combat, when their ship's record crosses a veterancy step." },
    achievement   = { f = "Professional achievement at the junior level.", by = "their superior",
                      req = "Their first operation completed." },
    combat_action = { f = "Active participation in combat under fire.", by = "automatic",
                      req = "Their ship fought in a battle while they commanded it (counted from the day they took that hull). Being in the sector is not enough." },
    campaign      = { f = "Service in a war or crisis the fleet fought. A campaign star for each named battle in it.", by = "automatic",
                      req = "Their ship fought in a named battle against a faction - one medal for each faction's war; each further battle in it adds a campaign star." },
    expeditionary = { f = "Operations outside your own territory.", by = "automatic",
                      req = "Their ship fought in another faction's space, away from your home space (sectors you own or hold a station in)." },
    deployment    = { f = "Extended operations away from home.", by = "automatic",
                      req = "A day or more on operations away from your home space (sectors you own or hold a station in); a star for each further deployment." },
    fleet_service = { f = "Long service.", by = "automatic",
                      req = "7, 30 and 90 days of service on record; a bar for each later step." },
    pin_void      = { f = "Qualified for void warfare in the line of battle.", by = "automatic",
                      req = "12 or more hours as an officer aboard an L or XL ship, and a battle survived." },
    pin_strike    = { f = "Qualified as a strike pilot.", by = "automatic",
                      req = "An S or M pilot with 10 or more battles flown." },
    pin_recon     = { f = "Qualified in deep reconnaissance.", by = "automatic",
                      req = "3 or more reconnaissance, exploration or sensor deployment tasks (satellites, probes, beacons) completed." },
    pin_logistics = { f = "Qualified in fleet logistics.", by = "automatic",
                      req = "10 or more trade, mining or supply runs completed." },
    cmd_space     = { f = "In command in space.", by = "automatic",
                      req = "Holds an Officer Corps command billet of Commander or higher." },
    cmd_station   = { f = "In command of a station.", by = "automatic",
                      req = "A station manager of yours holding a governor's mandate; a device after a full tour (6 days)." },
    flag_cmd      = { f = "Flag command.", by = "automatic",
                      req = "Held a billet of Commodore or higher." },
}
-- the honours the fleet awards TODAY (the code paths that exist); the rest are in the regulations and not yet awarded
AI_Influence.HONOURS_LIVE = { combat_action = true, sortie = true, commendation = true, achievement = true, fleet_service = true,
                              pin_void = true, pin_strike = true, cmd_space = true, flag_cmd = true,
                              order_merit = true, dcm = true, campaign = true, expeditionary = true, deployment = true,   -- #730
                              fleet_cross = true, silver_nova = true, bronze_comet = true,   -- #731
                              msm = true, pin_logistics = true, pin_recon = true,   -- #732
                              star_void = true, strike_cross = true,   -- #733
                              cmd_station = true,   -- #734
                              lifeline = true,   -- #742
                              scar = true }   -- #836 survival of a ship's loss is engine-proven (#831)
local KIND_WORD = { personal = "Personal decoration", unit = "Unit award", campaign = "Campaign and service", insignia = "Qualification insignia" }
-- pure: the guide, in precedence order -> { { code, name, kind, f, req, by, live, grades } }
function AI_Influence.HonoursGuide()
    local out = {}
    for _, h in ipairs(AI_Influence.HONOURS) do
        local i = AI_Influence.HONOURS_INFO[h.code] or {}
        out[#out + 1] = { code = h.code, name = h.name, kind = KIND_WORD[h.kind] or h.kind, group = h.kind, f = i.f or "", req = i.req or "",
                          by = i.by or "", live = AI_Influence.HONOURS_LIVE[h.code] == true,
                          grades = h.grades and table.concat(h.grades, ", ") or nil }
    end
    return out
end
AI_Influence.HONOURS_BY = BY
-- #746 pure: who in the fleet holds an honour -> count of officers, their names (with how many times), from the service records
function AI_Influence.HonoursFleetHolders(code, store, nameOf)
    local n, names = 0, {}
    for tok, rec in pairs(store or AI_Influence._honours or {}) do
        local a = type(rec) == "table" and type(rec.awards) == "table" and rec.awards[code] or nil
        if a then
            n = n + 1
            local who = nameOf and nameOf(tok) or nil
            if who and who ~= "" then names[#names + 1] = who .. (((tonumber(a.n) or 1) > 1) and (" (x" .. a.n .. ")") or "") end
        end
    end
    table.sort(names)
    return n, names
end
local WARFARE_PINS = { "pin_void", "pin_strike", "pin_recon", "pin_logistics" }

-- ---------------------------------------------------------------- the service record (pure helpers)
-- rec = { since = day, rankSince = day, awards = { [code] = { n, grade, stars, v, cites = { {t, d, ev} } } },
--         post = { cmd_space = day first held, ... }, promos = { {from, to, d, how} }, ev = { [evidenceId] = code } }
function AI_Influence.HonoursNewRecord(day, secs)
    return { since = day or 0, rankSince = day or 0, t0 = secs, rankT = secs, awards = {}, promos = {}, ev = {} }
end

-- pure: award one honour from one piece of evidence. One deed, one principal personal honour (SPEC-675 s3.1); a repeat of
-- the same honour is a device (stars), never a second medal. Returns true when the record changed.
function AI_Influence.HonoursAward(rec, code, evidence, cite, day, opts)
    local h = BY[code]
    if not (h and type(rec) == "table") then return false, "no such honour" end
    rec.awards, rec.ev = rec.awards or {}, rec.ev or {}
    evidence = tostring(evidence or "")
    if evidence == "" then return false, "no evidence" end
    local used = rec.ev[evidence]
    if used and BY[used] and BY[used].kind == "personal" and h.kind == "personal" then
        return false, "this deed already earned the " .. BY[used].name
    end
    local a = rec.awards[code]
    if a then
        for _, c in ipairs(a.cites or {}) do if c.ev == evidence then return false, "already awarded for this" end end
        a.n = (a.n or 1) + 1
    else
        a = { n = 1, cites = {} }
        rec.awards[code] = a
    end
    if opts and opts.grade then a.grade = math.max(a.grade or 0, opts.grade) end
    if opts and opts.v then a.v = true end
    -- #687 the citation is read out at a parade: when, where, aboard what, in which battle, and what he did there
    local cx = (type(opts) == "table" and type(opts.ctx) == "table") and opts.ctx or {}
    table.insert(a.cites, 1, { t = tostring(cite or ""):sub(1, 240), d = day, ev = evidence,
        sec = cx.sec, ship = cx.ship, bn = cx.bn, bk = cx.bk, ours = cx.ours, theirs = cx.theirs })
    while #a.cites > 6 do table.remove(a.cites) end
    rec.ev[evidence] = code
    return true
end

-- pure: take back an honour whose evidence did not hold (since: only a citation given on or after that day). The record keeps
-- what was taken back and why (rec.rescinded) - nothing is taken silently. -> true when the record changed
function AI_Influence.HonoursRescind(rec, code, evidence, why, day, since)
    local a = type(rec) == "table" and rec.awards and rec.awards[code]
    if not a then return false end
    local kept, took = {}, nil
    for _, c in ipairs(a.cites or {}) do
        if not took and c.ev == evidence and (tonumber(c.d) or 0) >= (tonumber(since) or 0) then took = c else kept[#kept + 1] = c end
    end
    if not took then return false end
    a.cites, a.n = kept, math.max(0, (a.n or 1) - 1)
    if a.n == 0 then rec.awards[code] = nil end
    if rec.ev then rec.ev[evidence] = nil end
    rec.rescinded = rec.rescinded or {}
    table.insert(rec.rescinded, 1, { code = code, ev = evidence, why = tostring(why or ""), d = day, given = took.d })
    while #rec.rescinded > 12 do table.remove(rec.rescinded) end
    return true
end

-- pure: counts the gate reads
local function personalCount(rec)
    local n = 0
    for code, a in pairs(rec and rec.awards or {}) do if BY[code] and BY[code].kind == "personal" then n = n + 1 end end
    return n
end
local function has(rec, code, minN)
    local a = rec and rec.awards and rec.awards[code]
    return a ~= nil and (a.n or 1) >= (minN or 1), a
end
local function campaigns(rec)
    local a = rec and rec.awards and rec.awards.campaign
    return a and (a.n or 1) or 0, a and (a.stars or 0) or 0
end

-- ---------------------------------------------------------------- the promotion gate (SPEC-675 s4, PROVISIONAL)
-- Every requirement is a check(rec, now) -> ok, "what is missing" (said in-world, by the officer).
local timedPromotionChecks = {}
local function elapsed(n, field, span)
    local function check(rec, now)
        local d = (tonumber(now) or 0) - (tonumber(rec[field]) or 0)
        return d >= n, n .. " day" .. (n == 1 and "" or "s") .. " " .. span .. " (has " .. math.max(0, math.floor(d)) .. ")"
    end
    timedPromotionChecks[check] = true
    return check
end
local function days(n) return elapsed(n, "rankSince", "in the present rank") end
local function svc(n) return elapsed(n, "since", "in service") end

local function meritOnly()
    return AI_Influence.CareerGatesOn and not AI_Influence.CareerGatesOn()
end
function AI_Influence.HonoursRequirementActive(check)
    return not timedPromotionChecks[check] or not meritOnly()
end
local function awardsN(n) return function(rec)
    local c = personalCount(rec)
    return c >= n, n .. " personal decoration" .. (n == 1 and "" or "s") .. " (holds " .. c .. ")"
end end
local function pin() return function(rec)
    for _, c in ipairs(WARFARE_PINS) do if has(rec, c) then return true, "" end end
    return false, "a warfare qualification (Void Warfare pin, Strike Wings, Deep Recon badge or Logistics device)"
end end
local function one(codes, label) return function(rec)
    for _, c in ipairs(codes) do
        -- #878 "bronze_comet2" = the Bronze Comet held twice: letters and underscores, then the count ([%w_]+ swallowed the
        -- digit and asked for an award called "bronze_comet2", which never exists - the second-Comet route to Commodore was dead)
        local code, n = c:match("^([%a_]+)(%d*)$")
        if has(rec, code, tonumber(n) or 1) then return true, "" end
    end
    return false, label
end end
local function insig(code, label) return function(rec) return has(rec, code), label end end
local function camp(nCamp, nStars, label) return function(rec)
    local c, s = campaigns(rec)
    return c >= nCamp and s >= (nStars or 0), label
end end
local function anyOf(list) return function(rec, now)
    for _, f in ipairs(list) do if f(rec, now) then return true, "" end end
    local _, l = list[1](rec, now)
    return false, l
end end
AI_Influence.PROMO_REQ = {
    -- #761 a service-day requirement that climbs with rank, beside the time in the present rank (1 service day = 1 game hour)
    lieutenant_commander = { anyOf({ awardsN(1), pin() }), days(1), svc(2) },
    commander    = { pin(), awardsN(2), days(2), svc(5) },
    captain      = { insig("cmd_space", "a command of their own (the Command in Space insignia)"),
                     one({ "commendation", "bronze_comet", "msm" }, "a Fleet Commendation, Bronze Comet or Meritorious Service Medal"),
                     awardsN(3), days(3), svc(10) },
    commodore    = { insig("cmd_space", "a command of their own (the Command in Space insignia)"),   -- #878 K4: the words match the rule
                     one({ "order_merit", "silver_nova", "bronze_comet2" }, "the Order of Merit, a Silver Nova or a second Bronze Comet"),
                     camp(1, 0, "service in at least one campaign"), days(5), svc(20) },
    rear_admiral = { insig("flag_cmd", "a flag command (the Flag Command star)"),
                     one({ "order_merit", "silver_nova" }, "the Order of Merit or a Silver Nova"),
                     camp(1, 2, "campaign service and two battle stars"), days(7), svc(35) },   -- #878 K4: stars count across campaigns
    admiral      = { one({ "dcm", "fleet_cross" }, "the Distinguished Command Medal or the Fleet Cross"),
                     camp(2, 0, "service in at least two campaigns"), insig("flag_cmd", "a flag command held"), days(10), svc(50) },
}
AI_Influence.PROMO_GATE = (AI_Influence.PROMO_GATE ~= false)

-- pure: may this record be promoted to `rank`? -> ok, { missing... }
function AI_Influence.HonoursCheck(rec, rank, now, required)
    local req = AI_Influence.PROMO_REQ[tostring(rank or "")]
    -- #276 (1202): "Promotions follow the regulations" OFF waives the record for the commander's own promotions, whatever Career
    -- requirements says; officers promoting each other pass required=true and still answer to merit
    if not req or (AI_Influence.PROMO_GATE == false and not required) then return true, {} end
    rec = rec or AI_Influence.HonoursNewRecord(now)
    local miss = {}
    for _, f in ipairs(req) do
        if AI_Influence.HonoursRequirementActive(f) then
            local ok, label = f(rec, now)
            if not ok and label and label ~= "" then miss[#miss + 1] = label end
        end
    end
    return #miss == 0, miss
end
-- #761 pure: what promotion TO a rank requires, read off the regulations themselves (the RANKS page cannot drift)
function AI_Influence.HonoursRequirementsText(rank)
    local req = AI_Influence.PROMO_REQ[tostring(rank or "")]
    if not req then return nil end
    local blank = AI_Influence.HonoursNewRecord(0)
    local out = {}
    for _, f in ipairs(req) do
        if AI_Influence.HonoursRequirementActive(f) then
            local _, label = f(blank, 0)
            if label and label ~= "" then out[#out + 1] = (tostring(label):gsub("%s*%(holds %d+%)", ""):gsub("%s*%(has %d+%)", "")) end
        end
    end
    return table.concat(out, "; ")
end
-- pure: the player's words order a FIELD PROMOTION (his discretion over the regulations)
function AI_Influence.HonoursOverride(said)
    -- #886 the one promotion read: "field promote", "field-promoting", "brevet", "acting Captain", "anyway" after the grant
    if AI_Influence.PromoRead then   -- #886 review: a failed read falls back to the old list below, never ends the turn
        local okR, rR = pcall(AI_Influence.PromoRead, said)
        if okR and type(rR) == "table" then return rR.field == true end
    end
    local t = " " .. tostring(said or ""):lower() .. " "
    return (t:find("anyway", 1, true) or t:find("regardless", 1, true) or t:find("field promotion", 1, true)
        or t:find("waive", 1, true) or t:find("discretion", 1, true)) and true or false
end

-- ---------------------------------------------------------------- the registry card (one load, kept in memory)
local TOKEN = "aic_honours"
AI_Influence.HONOURS_SCHEMA_V = 1
function AI_Influence.HonoursEnsure(cb)
    if type(AI_Influence._honours) == "table" then if cb then cb(AI_Influence._honours) end return end
    if not AI_Influence.LoadCard then return end
    AI_Influence._honWait = AI_Influence._honWait or {}
    if cb then table.insert(AI_Influence._honWait, cb) end
    if AI_Influence._honLoading then return end
    AI_Influence._honLoading = true
    AI_Influence.LoadCard(TOKEN, function(card)
        AI_Influence._honoursFutureV = nil
        local sv = type(card) == "table" and tonumber(card.sv) or nil
        if sv and sv > AI_Influence.HONOURS_SCHEMA_V then
            AI_Influence._honoursFutureV = sv
            log("service records schema v" .. sv .. " > supported v" .. AI_Influence.HONOURS_SCHEMA_V .. " - holding writes")
        elseif type(card) == "table" and type(card.rec) == "table" and sv == nil then
            log("service records migrated schema v0 -> v" .. AI_Influence.HONOURS_SCHEMA_V)
        end
        AI_Influence._honours = (type(card) == "table" and type(card.rec) == "table") and card.rec or {}
        AI_Influence._honLoading = nil
        -- #762b records stamped while the clock was dead start counting now (saved once)
        local _now, _mig = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or 0, 0
        for _, r in pairs(AI_Influence._honours) do if AI_Influence.ClockMigrate(r, _now) then _mig = _mig + 1 end end
        if _mig > 0 then AI_Influence._honoursDirty = true; log("service records: " .. _mig .. " stamped by the stopped clock now start counting from " .. math.floor(_now / 3600))
        else
            -- CLAUDE (#182 Step 1 A19, 2026-12-01): the records as loaded ARE the stored card - fingerprint them, so the first sweep
            -- after a load or UI reload does not rewrite the whole card (live: 233 records, 206 KB, every load)
            AI_Influence._honoursFp = table.concat(AI_Influence.HonoursPrint(AI_Influence._honours))
        end
        local n = 0
        for _ in pairs(AI_Influence._honours) do n = n + 1 end
        log("service records hydrated: " .. n)
        local w = AI_Influence._honWait or {}
        AI_Influence._honWait = nil
        for _, f in ipairs(w) do pcall(f, AI_Influence._honours) end
    end)
end
-- #902 R12 pure: a deterministic text of a plain table (keys sorted by type and value), to tell whether the records changed
function AI_Influence.HonoursPrint(t, out)
    out = out or {}
    if type(t) ~= "table" then out[#out + 1] = type(t):sub(1, 1) .. tostring(t); return out end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return (type(a) .. tostring(a)) < (type(b) .. tostring(b)) end)
    out[#out + 1] = "{"
    for _, k in ipairs(keys) do
        out[#out + 1] = type(k):sub(1, 1) .. tostring(k) .. "="
        AI_Influence.HonoursPrint(t[k], out)
        out[#out + 1] = ";"
    end
    out[#out + 1] = "}"
    return out
end
-- #902 R12 SAVED ONLY ON CHANGE. Every sweep (each corps pass, ~3.5 min) stored the whole 13.7 KB card whether or not a
-- record had changed: live, 66 stores in 3.9 h and not one AWARD. A save whose records equal the last one written is skipped.
-- -> true when it wrote
function AI_Influence.HonoursSave()
    if AI_Influence._honoursFutureV then return false end
    if type(AI_Influence._honours) ~= "table" or not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    local fp = table.concat(AI_Influence.HonoursPrint(AI_Influence._honours))
    if fp == AI_Influence._honoursFp then
        AI_Influence._honoursSkips = (AI_Influence._honoursSkips or 0) + 1
        return false
    end
    AI_Influence._honoursFp = fp
    local c = AI_Influence.NewCard()
    c.sv = AI_Influence.HONOURS_SCHEMA_V
    c.rec = AI_Influence._honours
    AI_Influence.StoreCard(TOKEN, c)
    return true
end
local function today() return (AI_Influence.GameDay and AI_Influence.GameDay()) or 0 end
-- the officer's record, created on first sight ("on record since" is when the corps first saw him - nothing older is
-- invented)
function AI_Influence.HonoursRecord(token)
    if not token or token == "" or type(AI_Influence._honours) ~= "table" then return nil end
    local r = AI_Influence._honours[token]
    if not r then
        r = AI_Influence.HonoursNewRecord(today(), AI_Influence.GameSeconds and AI_Influence.GameSeconds() or nil)
        AI_Influence._honours[token] = r
        -- #759 a new record is SAVED. Live (Ken): "time in rank ... zero. Nobody has any time in their rank" - a record was
        -- only saved with an award or a promotion, so every other officer's was re-created (since = now) on each UI reload
        -- or load. Flushed on the next tick, so a first census of 40 officers is one write.
        AI_Influence._honoursDirty = true
    end
    return r
end
if RegisterEvent then
    RegisterEvent("aic.http.update", function()
        if AI_Influence._honoursDirty and type(AI_Influence._honours) == "table" then
            AI_Influence._honoursDirty = nil
            pcall(AI_Influence.HonoursSave)
        end
    end)
end
-- #762b pure: a start stamped while the clock was dead (0, before #762) is UNKNOWN, not "the start of the game" - it starts
-- counting now. Never touches a real stamp (t0 > 0). -> true when it changed something. Works on a service record or a seat.
function AI_Influence.ClockMigrate(x, now)
    now = tonumber(now) or 0
    if type(x) ~= "table" or now < 3600 then return false end
    local day, changed = math.floor(now / 3600), false
    if (tonumber(x.t0) or 0) <= 0 and (tonumber(x.since) or 0) <= 0 and (x.since ~= nil or x.t0 ~= nil) then x.t0, x.since, changed = now, day, true end
    if (tonumber(x.rankT) or 0) <= 0 and (tonumber(x.rankSince) or 0) <= 0 and (x.rankSince ~= nil or x.rankT ~= nil) then x.rankT, x.rankSince, changed = now, day, true end
    if (tonumber(x.ts) or 0) <= 0 and x.d ~= nil and (tonumber(x.d) or 0) <= 0 then x.ts, x.d, changed = now, day, true end
    return changed
end
-- #759 pure: a span of game time as the player reads it ("3 h 20 min", "under a minute")
function AI_Influence.ServiceSpan(secs)
    secs = math.max(0, math.floor(tonumber(secs) or 0))
    if secs < 60 then return "under a minute" end
    local h, m = math.floor(secs / 3600), math.floor((secs % 3600) / 60)
    if h == 0 then return m .. " min" end
    return h .. " h" .. ((m > 0) and (" " .. m .. " min") or "")
end
-- #759 pure: the three clocks of a record (seconds): in service, in rank (and in post, from the corps seat)
function AI_Influence.ServiceClocks(rec, seat, now)
    if type(rec) ~= "table" then return nil end
    now = tonumber(now) or 0
    local t0 = tonumber(rec.t0) or ((tonumber(rec.since) or 0) * 3600)
    local tr = tonumber(rec.rankT) or ((tonumber(rec.rankSince) or 0) * 3600)
    local tp = (type(seat) == "table") and (tonumber(seat.ts) or ((tonumber(seat.d) or 0) * 3600)) or nil
    return now - t0, now - tr, tp and (now - tp) or nil
end

-- #886 the gate, once, for the prompt and the rank gate alike: -> ok, missing {list}, field (true when a field promotion
-- carried it), why ("regs" | "vacancy" | "pending"). field = the commander's field promotion (his discretion over the record).
function AI_Influence.HonoursPromoGateF(token, rank, field)
    if AI_Influence.CorpsNcmMember and AI_Influence.CorpsNcmMember(AI_Influence._corps, token) then
        return false, { "this pilot serves in the non-commissioned ranks" }, nil, "ncm"
    end
    -- #767 the establishment: a rank needs an open billet of it (independent of the service-record regulations)
    local okV, whyV = true, nil
    local merit = meritOnly()
    if AI_Influence.CorpsVacancyGate then okV, whyV = AI_Influence.CorpsVacancyGate(rank, token) end
    local checkRecord = AI_Influence.PROMO_GATE ~= false   -- #276
    if type(AI_Influence._honours) ~= "table" and checkRecord then AI_Influence.HonoursEnsure() end
    if not checkRecord then
        if okV then return true, {} end
        return false, { tostring(whyV) }, nil, "vacancy"   -- #886 K4: not even a field promotion makes a billet that is not there
    end
    -- #886 fail closed: a record not read yet grants nothing (it used to grant a plain promotion with no check at all)
    if type(AI_Influence._honours) ~= "table" then return false, { "their service record, which Fleet Personnel is still reading" }, nil, "pending" end
    local rec = AI_Influence.HonoursRecord(token)
    local ok, miss = AI_Influence.HonoursCheck(rec, rank, today())
    if not okV then ok = false; miss[#miss + 1] = whyV end
    if ok then return true, {} end
    if not okV then return false, miss, nil, "vacancy" end   -- #886 K4: #688 overrides the record, never the establishment (#767)
    if field and not merit then return true, miss, true end   -- #688 acting, lacking: keep what
    return false, miss, nil, "regs"
end
-- the gate as the conversation path used it: -> ok, missingText (nil when ok), field
function AI_Influence.HonoursPromoGate(token, rank, said)
    local ok, miss, field = AI_Influence.HonoursPromoGateF(token, rank, AI_Influence.HonoursOverride(said))
    if ok and not field then return true end
    return ok, table.concat(miss or {}, "; "), field
end
-- #886 D5 pure-ish: what promotion TO a rank requires, against HIS record, with how each missing honour is earned (the
-- criteria never reached the officer before - only the hub's guide had them). Labels and names come off the regulations.
function AI_Influence.HonoursCriteriaBlock(token, rank)
    local req = AI_Influence.PROMO_REQ[tostring(rank or "")]
    if not req then return "" end
    local now = today()
    local rec = (token and AI_Influence.HonoursRecord(token)) or AI_Influence.HonoursNewRecord(now)
    local blank = AI_Influence.HonoursNewRecord(0)
    local parts, how, seen = {}, {}, {}
    for _, f in ipairs(req) do
        if AI_Influence.HonoursRequirementActive(f) then
            local ok, label = f(rec, now)
            local _, generic = f(blank, 0)
            local l = (label and label ~= "") and label or generic
            parts[#parts + 1] = tostring(l) .. (ok and " - MET" or " - not yet")
            if not ok then
                for _, h in ipairs(AI_Influence.HONOURS) do
                    local nm = h.name:gsub(" insignia$", ""):gsub(" pin$", "")
                    if not seen[h.code] and (tostring(generic):find(nm, 1, true) or tostring(generic):find(h.short, 1, true)) and AI_Influence.HONOURS_INFO[h.code] then
                        seen[h.code] = true
                        how[#how + 1] = h.name .. ": " .. (AI_Influence.HONOURS_INFO[h.code].req:match("^(.-%.)%s") or AI_Influence.HONOURS_INFO[h.code].req)
                    end
                end
                if tostring(generic):find("campaign", 1, true) and not seen.campaign then
                    seen.campaign = true
                    how[#how + 1] = "Campaign Medal: " .. (AI_Influence.HONOURS_INFO.campaign.req:match("^(.-%.)%s") or AI_Influence.HONOURS_INFO.campaign.req)
                end
            end
        end
    end
    local n = AI_Influence.RankN and AI_Influence.RankN(rank)
    local title = (n and AI_Influence.RANK_TITLES and AI_Influence.RANK_TITLES[n]) or tostring(rank)
    local policy = meritOnly() and "earned merit from your record" or "the Fleet's regulations, against your record; a service day is one hour of play"
    local s = " WHAT PROMOTION TO " .. string.upper(title) .. " REQUIRES (" .. policy .. "): " .. table.concat(parts, "; ") .. "."
    if #how > 0 then s = s .. " HOW THE MISSING ONES ARE EARNED: " .. table.concat(how, " | ") end
    if #s > 1000 then s = s:sub(1, 997) .. "..." end
    return s .. " When he asks, tell him plainly what is met, what is not, and how it is earned."
end
-- a granted rank starts the time-in-rank clock and goes into the promotion history
function AI_Influence.HonoursPromoted(token, from, to, how)
    local rec = AI_Influence.HonoursRecord(token)
    if not rec then return end
    rec.rankSince = today()
    rec.rankT = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or nil   -- #759 the exact moment
    rec.promos = rec.promos or {}
    table.insert(rec.promos, 1, { from = from, to = to, d = rec.rankSince, how = how })
    while #rec.promos > 12 do table.remove(rec.promos) end
    AI_Influence.HonoursSave()
end

-- ---------------------------------------------------------------- H2a: evidence the engine already records
-- pure: one officer's standing service, from the roster: his ship's record (kills:wingkills:battles:minutes) counted ONLY
-- from the moment he was first seen on that hull (SPEC-626: a new captain inherits nothing), his Officer Corps billet,
-- and his time on record. -> the codes awarded this time.
local RANK_N = { lieutenant = 1, lieutenant_commander = 2, commander = 3, captain = 4, commodore = 5, rear_admiral = 6, admiral = 7 }
AI_Influence.HONOURS_SERVICE = { sortieEvery = 5, wingsAt = 10, voidMins = 720, serviceDays = { 7, 30, 90 },   -- provisional
                                  oomDays = 5, oomOps = 3, dcmDays = 7, dcmOps = 2, deployDays = 1 }   -- #730 SPEC-675 s2
function AI_Influence.HonoursFromService(rec, o, vet, billet, now)
    local C, made = AI_Influence.HONOURS_SERVICE, {}
    -- #687 where he was and the named battle he fought in (aic_battles: an ace entry by his seed, else same sector and hour)
    local ctx = { sec = o and o.sector, ship = o and o.ship }
    local bt = AI_Influence.HonoursBattleFor and AI_Influence.HonoursBattleFor(o, now) or nil
    if bt then ctx.bn, ctx.bk, ctx.ours, ctx.theirs, ctx.sec = bt.nm, bt.k, bt.ours, bt.theirs, bt.sec or ctx.sec end
    local fought = false   -- #730 his ship fought a battle since the last sweep
    local function aw(code, ev, cite, opts)
        opts = opts or {}
        opts.ctx = ctx
        if AI_Influence.HonoursAward(rec, code, ev, cite, now, opts) then made[#made + 1] = code end
    end
    rec.base = rec.base or {}
    if type(vet) == "table" and o and o.id and o.id ~= "" then
        local b = rec.base[o.id]
        if not b then
            -- first sight on this hull: its past is the ship's, not his
            rec.base[o.id] = { b = vet.battles or 0, k = vet.kills or 0, m = vet.mins or 0, d = now }
            b = rec.base[o.id]
        end
        local db, dm = (vet.battles or 0) - b.b, (vet.mins or 0) - b.m
        local tag = o.id .. "@" .. tostring(b.d)
        local ship = tostring(o.ship or "his ship")
        if db >= 1 then aw("combat_action", "car:" .. tag, "came under fire and fought aboard the " .. ship); fought = true end
        if o.cls == "S" or o.cls == "M" then
            for i = 1, math.floor(db / C.sortieEvery) do
                aw("sortie", "sortie:" .. tag .. ":" .. i, (i * C.sortieEvery) .. " battles flown aboard the " .. ship)
            end
            if db >= C.wingsAt then aw("pin_strike", "wings:" .. tag, "qualified in action - " .. db .. " battles aboard the " .. ship) end
        elseif dm >= C.voidMins and db >= 1 then
            aw("pin_void", "void:" .. tag, "qualified aboard the " .. ship .. " - " .. math.floor(dm / 60) .. " hours and a battle")
        end
    end
    if billet and billet.id then
        local rn = RANK_N[tostring(billet.rank)] or 0
        if rn >= 3 then aw("cmd_space", "cmd:" .. billet.id, "in command - " .. tostring(billet.scope or billet.id)) end
        if rn >= 5 then aw("flag_cmd", "flag:" .. billet.id, "flag command - " .. tostring(billet.scope or billet.id)) end
    end
    -- #731 (GH #52) VALOUR, from the named battle he fought as one of the fleet's killers. Every kill the battle tracker
    -- counts is a capital ship (it watches L/XL ships and the player's own), so his kills ARE capital kills. He is on the
    -- roster, so he survived. "Won" = the enemy lost more ships than the fleet did. One deed, one decoration - the highest
    -- it earns (Fleet Cross > Silver Nova > Bronze Comet). The hull is his ship's at the battle's close.
    if bt and bt.id and tonumber(bt.k) and bt.k >= 1 then
        local won = (tonumber(bt.theirs) or 0) > (tonumber(bt.ours) or 0)
        local hull = tonumber(bt.hull) or -1
        local hurt = hull >= 0 and hull < 50
        local where = tostring(bt.nm or "the battle")
        local ev = "valour:" .. tostring(bt.id)
        local pw, hw = tonumber(bt.pw), tonumber(bt.hw)
        local outnumbered = pw and hw and pw > 0 and hw > pw
        local twoToOne = pw and hw and pw > 0 and hw >= 2 * pw
        local cls = tostring(o and o.cls or "")
        if won and twoToOne and hull >= 0 and hull < 25 and not (rec.awards and rec.awards.star_void) then
            -- #733 the Star of the Void: once in a career
            aw("star_void", ev, "at " .. where .. ", against a force more than twice the fleet's, destroyed " .. bt.k .. " capital ship"
                .. (bt.k == 1 and "" or "s") .. " and brought the " .. tostring(o and o.ship or "ship") .. " through at " .. math.floor(hull) .. "% hull")
        elseif (cls == "S" or cls == "M") and outnumbered and bt.k >= 2 then
            -- #733 the Strike Cross: a fighter pilot's capital kills while the fleet was outnumbered
            aw("strike_cross", ev, "at " .. where .. ", flying the " .. tostring(o and o.ship or "ship") .. ", destroyed " .. bt.k .. " capital ships while the fleet was outnumbered")
        elseif won and hurt then
            aw("fleet_cross", ev, "at " .. where .. ", destroyed " .. bt.k .. " capital ship" .. (bt.k == 1 and "" or "s") .. " and brought the " .. tostring(o and o.ship or "ship")
                .. " through at " .. math.floor(hull) .. "% hull")
        elseif hurt and bt.k >= 3 then
            aw("silver_nova", ev, "at " .. where .. ", destroyed " .. bt.k .. " capital ships with the " .. tostring(o and o.ship or "ship") .. " at " .. math.floor(hull) .. "% hull")
        elseif won then
            aw("bronze_comet", ev, "at " .. where .. ", destroyed " .. bt.k .. " capital ship" .. (bt.k == 1 and "" or "s") .. " in a battle the fleet won")
        end
    end
    -- #730 (GH #52) SERVICE DECORATIONS from his tour and the operations completed under him (the merit tally, #675)
    local ops = (rec.tally and tonumber(rec.tally.ops)) or 0
    if billet and billet.id then
        local rn = RANK_N[tostring(billet.rank)] or 0
        local seat = AI_Influence._corps and AI_Influence._corps.seat and AI_Influence._corps.seat[billet.id]
        local tour = (seat and seat.t == (o and o.token) and tonumber(seat.d)) and ((tonumber(now) or 0) - tonumber(seat.d)) or 0
        -- Order of Merit, three grades: each needs the one below, a longer tour and more operations
        local a = rec.awards and rec.awards.order_merit
        local g = (a and a.grade) or 0
        if rn >= 4 and g < 3 and tour >= C.oomDays * (g + 1) and ops >= C.oomOps * (g + 1) then
            local grades = BY.order_merit.grades
            aw("order_merit", "oom:" .. (g + 1), "as " .. tostring(billet.scope or "a commander") .. " - " .. math.floor(tour) .. " days in command, "
                .. ops .. " operations completed (" .. grades[g + 1] .. ")", { grade = g + 1 })
            if rec.awards.order_merit then rec.awards.order_merit.n = 1 end   -- a grade, not a repeat award
        end
        if rn >= 5 and tour >= C.dcmDays and ops >= C.dcmOps then
            aw("dcm", "dcm:" .. billet.id, "in flag command of " .. tostring(billet.scope or billet.id) .. " for " .. math.floor(tour) .. " days, "
                .. ops .. " operations completed under his command")
        end
    end
    -- #730 CAMPAIGN MEDAL: a war the fleet fought (one medal per enemy faction), a campaign star for each named battle in it
    if fought and bt and bt.id then
        rec.cstars = rec.cstars or {}
        for _, f in ipairs(bt.foes or {}) do
            local fn = (AI_Influence.FactionName and AI_Influence.FactionName(f)) or f
            aw("campaign", "camp:" .. f, "the campaign against the " .. fn)
            rec.cstars[f .. "|" .. tostring(bt.id)] = true
        end
        local n = 0
        for _ in pairs(rec.cstars) do n = n + 1 end
        if rec.awards.campaign then rec.awards.campaign.stars = math.max(0, n - (rec.awards.campaign.n or 1)) end   -- the first battle of each campaign is the medal itself
    end
    -- #730 EXPEDITIONARY MEDAL: fought outside home space, in another faction's space (a device for each further one)
    if fought and o and o.home == false and tostring(o.secOwner or "") ~= "" and o.secOwner ~= "player" then
        local fn = (AI_Influence.FactionName and AI_Influence.FactionName(o.secOwner)) or o.secOwner
        aw("expeditionary", "exp:" .. o.secOwner, "operations in " .. tostring(o.sector or "foreign space") .. ", " .. fn .. " space")
    end
    -- #730 DEEP SPACE DEPLOYMENT RIBBON: a day or more on operations away from home space; a star for each further deployment
    if o and o.home ~= nil then
        if o.home then rec.awaySince = nil
        else
            rec.awaySince = rec.awaySince or now
            if (tonumber(now) or 0) - rec.awaySince >= C.deployDays then
                aw("deployment", "dep:" .. tostring(rec.awaySince), math.floor((tonumber(now) or 0) - rec.awaySince) .. " day(s) on operations away from home space")
            end
        end
    end
    local served = (tonumber(now) or 0) - (tonumber(rec.since) or 0)
    for _, d in ipairs(C.serviceDays) do
        if served >= d then aw("fleet_service", "service:" .. d, d .. " days of service on record") end
    end
    return made
end

-- #687 pure: the named battle this officer fought in, if the chronicle holds one. An ace entry with his seed is certain;
-- otherwise a battle in his sector within two hours where the player's fleet took part. -> { nm, sec, k, ours, theirs }
function AI_Influence.HonoursBattleFor(o, now, list)
    list = list or (AI_Influence._battles and AI_Influence._battles.list) or {}
    if type(o) ~= "table" then return nil end
    local function pack(b, k)
        local theirs = 0
        for f, n in pairs(b.lost or {}) do if f ~= "player" then theirs = theirs + (tonumber(n) or 0) end end
        local foes = {}   -- #730 the factions this battle was fought against (campaigns are per war)
        for f in pairs(b.lost or {}) do if f ~= "player" then foes[#foes + 1] = f end end
        for f in pairs(b.kill or {}) do if f ~= "player" then local dup = false; for _, x in ipairs(foes) do if x == f then dup = true end end; if not dup then foes[#foes + 1] = f end end end
        table.sort(foes)
        -- #733 the weight of each side at the start (nil when the battle predates the force record)
        local pw, hw
        if type(b.force) == "table" and next(b.force) then
            pw, hw = tonumber(b.force.player) or 0, 0
            for _, f in ipairs(foes) do hw = hw + (tonumber(b.force[f]) or 0) end
        end
        return { nm = (b.names and b.names.player) or ("the battle in " .. tostring(b.sec)), sec = b.sec, k = k,
                 ours = tonumber(b.lost and b.lost.player) or 0, theirs = theirs, id = b.id, foes = foes, pw = pw, hw = hw }
    end
    for i = #list, 1, -1 do
        local b = list[i]
        for _, ace in ipairs(b.aces or {}) do
            if o.seed and tostring(ace.seed) == tostring(o.seed) then local r = pack(b, tonumber(ace.n)); r.hull = tonumber(ace.hull); return r end
        end
    end
    for i = #list, 1, -1 do
        local b = list[i]
        if b.sec == o.sector and math.abs((tonumber(b.hour) or -99) - (tonumber(now) or 0)) <= 2
            and ((b.lost and b.lost.player) or (b.kill and b.kill.player)) then return pack(b, nil) end
    end
    return nil
end

-- #687 pure: the date as the galaxy writes it (vanilla Helper.convertGameTimeToXTimeString), from the mod's hour clock
function AI_Influence.HonoursDate(d)
    local H = rawget(_G, "Helper")
    if H and H.convertGameTimeToXTimeString and tonumber(d) then
        local ok, s = pcall(H.convertGameTimeToXTimeString, (tonumber(d) or 0) * 3600, true)
        if ok and s then return (tostring(s):gsub("%s+$", "")) end
    end
    return "hour " .. tostring(math.floor(tonumber(d) or 0)) .. " of the campaign"
end

-- #687 pure: the citation as it is read at a parade (Ken: "they explain why you earned that medal, when it was, and some
-- details about it"). Built ONLY from what the record holds - date, sector, ship, the named battle, the numbers.
-- #727 (Ken: "it should say something like 'for these actions he/she was awarded the [Decoration]' ... a realistic
-- description - research the speeches officers get when they are awarded medals"). The form of a real naval citation
-- (e.g. a 1969 Navy Commendation Medal, hmm-364.org): "The Secretary of the Navy takes pleasure in presenting the X to
-- RANK NAME for service as set forth in the following CITATION: For meritorious service while serving with <unit> in
-- connection with <operations> <where>, <when>. <what he did, specifically>. By his initiative, superb professionalism
-- and loyal devotion to duty, RANK NAME ... upheld the finest traditions of <the service>." A Combat Action Ribbon has no
-- citation in life - it is awarded for active participation in combat - so it reads as an award line, not a citation.
local OPEN = {
    star_void    = "For conspicuous gallantry and intrepidity at the risk of life above and beyond the call of duty",
    fleet_cross  = "For extraordinary heroism",
    silver_nova  = "For conspicuous gallantry in action",
    strike_cross = "For heroism and extraordinary achievement in flight",
    bronze_comet = "For heroic achievement",
    lifeline     = "For heroism not involving conflict with an enemy",
    scar         = "For wounds received in action against an enemy",
    dcm          = "For exceptionally meritorious service in a duty of great responsibility",
    order_merit  = "For exceptionally meritorious conduct in the performance of outstanding service",
    msm          = "For outstanding meritorious service",
    commendation = "For meritorious achievement",
    achievement  = "For professional achievement",
    sortie       = "For meritorious achievement while participating in flight",
}
local HEROIC = { star_void = true, fleet_cross = true, silver_nova = true, strike_cross = true, bronze_comet = true, lifeline = true }
local function cap(s) s = tostring(s or ""); return s:sub(1, 1):upper() .. s:sub(2) end
-- the deed itself, from the record's facts only (never the old one-line evidence repeated back)
local function deed(code, c, who, his)
    local bk, theirs, ours = tonumber(c.bk) or 0, tonumber(c.theirs) or 0, tonumber(c.ours) or 0
    local fight = ""
    if bk > 0 then
        fight = " Under enemy fire, " .. who .. " fought " .. his .. " ship through the engagement, and the " .. tostring(c.ship or "ship")
            .. " accounted for " .. bk .. " of the enemy" .. ((theirs > 0) and (" of the " .. theirs .. " lost on their side") or "") .. "."
    elseif theirs > 0 then
        fight = " " .. cap(who) .. " held " .. his .. " station through an engagement that cost the enemy " .. theirs .. " ship"
            .. (theirs == 1 and "" or "s") .. ((ours > 0) and (" and the fleet " .. ours) or "") .. "."
    end
    local t = tostring(c.t or "")
    if code == "combat_action" then
        return (fight ~= "") and fight or (" " .. cap(who) .. " came under enemy fire and fought " .. his .. " ship through the engagement.")
    elseif code == "sortie" then
        return " " .. cap(who) .. " completed " .. (t:match("^(%d+) battles") or "repeated") .. " combat sorties." .. fight
    elseif code == "commendation" then
        return " " .. cap(who) .. " was commended by " .. his .. " superior" .. ((t ~= "") and (": " .. t:gsub("^commended by his superior:?%s*", "")) or "") .. "."
    elseif code == "achievement" then
        return " " .. cap(who) .. " carried " .. his .. " first operation through to completion" .. (t:match("with the (.+)$") and (" with the " .. t:match("with the (.+)$")) or "") .. "."
    end
    return (fight ~= "") and fight or ((t ~= "") and (" " .. cap(t:gsub("%.$", "")) .. ".") or "")
end
function AI_Influence.HonoursCitation(code, c, who, female)
    if type(c) ~= "table" then return "" end
    who = tostring(who or "The officer")
    local his = female and "her" or "his"
    local h = BY[code]
    local name = h and h.name or tostring(code)
    local date = AI_Influence.HonoursDate(c.d)
    local where = ((c.ship and c.ship ~= "") and (" aboard the " .. tostring(c.ship)) or "")
        .. ((c.bn and c.bn ~= "") and (" in combat operations at " .. tostring(c.bn)) or "")
        .. ((c.sec and c.sec ~= "") and (" in " .. tostring(c.sec)) or "")
    if h and h.kind == "personal" and OPEN[code] then
        local close = HEROIC[code]
            and (" By " .. his .. " courage under fire and steadfast devotion to duty, " .. who .. " upheld the finest traditions of the Fleet.")
            or (" By " .. his .. " initiative, professional skill and loyal devotion to duty, " .. who .. " upheld the finest traditions of the Fleet.")
        return "The Commander takes pleasure in presenting the " .. string.upper(name) .. " to " .. who
            .. " for service as set forth in the following citation: \"" .. OPEN[code] .. " while serving" .. ((where ~= "") and where or " with the Fleet")
            .. " on " .. date .. "." .. deed(code, c, who, his) .. close .. "\""
    elseif code == "combat_action" then
        return "Awarded the Combat Action Ribbon for active participation in combat" .. where .. " on " .. date .. "." .. deed(code, c, who, his)
    end
    -- campaign and service ribbons: an award line with what it records
    local t = tostring(c.t or "")
    return "Awarded the " .. name .. " on " .. date .. ((t ~= "") and (": " .. t) or "") .. "."
end

-- live: the roster arrived (Officer Corps tick, or the CORPS tab) - evaluate every officer, announce once
local NAME = function(code) return BY[code] and BY[code].name or code end
function AI_Influence.HonoursSweep(officers)
    if type(AI_Influence._honours) ~= "table" then AI_Influence.HonoursEnsure(function() AI_Influence.HonoursSweep(officers) end) return end
    local now = today()
    local st, L = AI_Influence._corps, AI_Influence.CorpsLayout and AI_Influence.CorpsLayout()
    local news = {}
    -- CIVIL-CREW-2: civilian crew earn no navy honours (Ken 2026-11-26)
    for _, o in ipairs((AI_Influence.CorpsNavyOnly and AI_Influence.CorpsNavyOnly(officers)) or officers or {}) do
        local rec = AI_Influence.HonoursRecord(o.token)
        local ncm = AI_Influence.CorpsNcmMember and AI_Influence.CorpsNcmMember(st, o)
        local billet
        local bid = not ncm and type(st) == "table" and st.by and st.by[o.token]
        -- CAREERS-1: a debug-filled acting billet participates in the same service rules.
        if bid and L and L.byId[bid] then billet = { id = bid, rank = L.byId[bid].rank, scope = L.byId[bid].scope } end
        local vet = AI_Influence.VetParse and AI_Influence.VetParse(o.vet) or nil
        local made = AI_Influence.HonoursFromService(rec, o, vet, billet, now)
        -- #688 ACTING, LACKING QUALIFICATION: when his record meets the regulations for the rank he holds, he is confirmed
        local reg = not ncm and AI_Influence._rankRegistry and AI_Influence._rankRegistry[o.token]
        if reg and not reg.a and rec.promos and rec.promos[1] and rec.promos[1].how == "field promotion" and rec.promos[1].to == reg.r
            and AI_Influence.RankMarkActing then   -- a field promotion from before acting ranks existed
            local okR, missR = AI_Influence.HonoursCheck(rec, reg.r, now)
            if not okR then AI_Influence.RankMarkActing(o.token, table.concat(missR or {}, "; ")); rec.promos[1].how = "acting" end
        end
        -- #767 the promotion policy determines whether confirmation needs an open billet
        if reg and reg.a and AI_Influence.HonoursCheck(rec, reg.r, now) and AI_Influence.RankConfirm
            and ((not AI_Influence.CorpsVacancyGate or AI_Influence.CorpsVacancyGate(reg.r, o.token))
                 or (AI_Influence.CorpsHoldsBillet and AI_Influence.CorpsHoldsBillet(o.token, reg.r))) then   -- #886 his own seat is not another man's billet
            AI_Influence.RankConfirm(o.token, reg.r)
            news[#news + 1] = tostring(o.name) .. " - confirmed in rank"
        end
        for _, code in ipairs(made) do
            -- the service ribbon and qualification pins are noted quietly; decorations are announced
            if BY[code] and BY[code].kind == "personal" then news[#news + 1] = tostring(o.name) .. " - " .. NAME(code) end
            log("AWARD " .. tostring(o.name) .. " (" .. tostring(o.token) .. "): " .. NAME(code))
        end
    end
    AI_Influence.HonoursSave()
    if #news > 0 and AddUITriggeredEvent then
        local ht = "HONOURS - " .. #news .. " award" .. (#news == 1 and "" or "s")
        local hb = "Fleet Personnel records the following awards: " .. table.concat(news, "; ") .. "."
        -- CLAUDE VOICE-ALL V6 (AGENT-WAYS)
        if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(ht, hb, "normal", "")) then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = ht, body = hb, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
        end
    end
end

-- #732 (GH #52) THE NON-COMBAT PATH (SPEC-675 rule 6: "a non-combat career is real"). Every order of his that ran to its
-- end is counted by kind - trade, mining and supply runs; exploration and sensor deployments - from the order lifecycle's
-- own end receipts (#509/#571): "step N <verb> to <ship id>: FINISHED|COMPLETED - ...". Cancelled, replaced or failed
-- orders count for nothing.
AI_Influence.HONOURS_WORK = { msmAt = 5, logiAt = 10, reconAt = 3 }
local WORK_LOGI = { trade = 1, mine = 1, sell = 1, buy = 1, sell_best = 1, mine_best = 1, autotrade = 1, automine = 1, middleman = 1,
                    mine_here = 1, dock_trade = 1, collect = 1, resupply = 1 }   -- SPEND A: supply_fleet orders ships built - no run
local WORK_RECON = { explore = 1, deploy_sat = 1, deploy_probe = 1, deploy_beacon = 1, recon = 1 }   -- #735 recon
-- pure: an order-end receipt line -> kind ("logi"|"recon"), the executing ship's id, the verb; nil when it does not count
function AI_Influence.HonoursWorkKind(line)
    local v, id, k = tostring(line or ""):match("step %d+ ([%w_]+) to ([%w%-]+): (%u+)")
    if not v or not (k == "FINISHED" or k == "COMPLETED") then return nil end
    if WORK_LOGI[v] then return "logi", id, v end
    if WORK_RECON[v] then return "recon", id, v end
    return nil
end
-- pure: the awards a work tally earns -> list of codes awarded now
function AI_Influence.HonoursFromWork(rec, kind, now, ship)
    local W, made = AI_Influence.HONOURS_WORK, {}
    rec.tally = rec.tally or {}
    local n = tonumber(rec.tally[kind]) or 0
    local on = ship and (" aboard the " .. tostring(ship)) or ""
    if kind == "logi" then
        if n >= W.msmAt and AI_Influence.HonoursAward(rec, "msm", "msm:logi", n .. " trade, mining and supply runs completed" .. on, now) then made[#made + 1] = "msm" end
        if n >= W.logiAt and AI_Influence.HonoursAward(rec, "pin_logistics", "logi:" .. W.logiAt, n .. " trade, mining and supply runs completed" .. on, now) then made[#made + 1] = "pin_logistics" end
    elseif kind == "recon" then
        if n >= W.reconAt and AI_Influence.HonoursAward(rec, "pin_recon", "recon:" .. W.reconAt, n .. " exploration and sensor deployment tasks completed" .. on, now) then made[#made + 1] = "pin_recon" end
    end
    return made
end
-- #742 (GH #52) THE LIFELINE MEDAL (SPEC-675 #7, "heroism not involving the enemy"): an escort, supply or delivery run
-- that ran to its end (FINISHED/COMPLETED - his ship alive) with hostile ships in the sector when it ended. The hostile
-- count is the engine's (MD Order_end_apply, ishostileto), never the officer's word. At most one a day per ship.
local LIFELINE_VERBS = { escort = "escort", guard = "escort", resupply = "supply run",   -- SPEND A: supply_fleet is no supply run
                         trade = "delivery", sell = "delivery", buy = "delivery", dock_trade = "delivery", collect = "delivery" }
-- pure: an order-end receipt line + the hostile count -> the executing ship's id and what kind of run it was; nil otherwise
function AI_Influence.HonoursLifelineCase(line, hostn)
    local v, id, k = tostring(line or ""):match("step %d+ ([%w_]+) to ([%w%-]+): (%u+)")
    if not v or not (k == "FINISHED" or k == "COMPLETED") then return nil end
    if not LIFELINE_VERBS[v] or (tonumber(hostn) or 0) < 1 then return nil end
    return id, LIFELINE_VERBS[v]
end
-- pure: award it -> true when awarded now
function AI_Influence.HonoursLifeline(rec, id, what, hostn, now, ship, sec)
    local n = math.floor(tonumber(hostn) or 0)
    local cite = "brought his " .. tostring(what) .. " to its end with " .. n .. " hostile ship" .. (n == 1 and "" or "s") .. " in the sector"
        .. ((sec and sec ~= "") and (" at " .. tostring(sec)) or "") .. (ship and (", aboard the " .. tostring(ship)) or "")
    return AI_Influence.HonoursAward(rec, "lifeline", "life:" .. tostring(now) .. ":" .. tostring(id), cite, now,
        { ctx = { sec = (sec ~= "" and sec or nil), ship = ship } }) == true
end

-- #734 (GH #52) the Station Command insignia: a station manager of yours holding a governor's mandate (#670). Granted
-- the first time the mod sees him in command; the "post-tour" device after 6 days in it. gov = "sectors :: mandate".
function AI_Influence.HonoursGovernor(token, gov)
    if not token or token == "" or tostring(gov or "") == "" then return end
    if type(AI_Influence._honours) ~= "table" then AI_Influence.HonoursEnsure(function() AI_Influence.HonoursGovernor(token, gov) end) return end
    local rec = AI_Influence.HonoursRecord(token)
    if not rec then return end
    local now = today()
    local secs = tostring(gov):match("^(.-)%s*::") or tostring(gov)
    rec.govSince = rec.govSince or now
    local got = AI_Influence.HonoursAward(rec, "cmd_station", "gov:" .. secs, "governor of " .. secs, now)
    if now - rec.govSince >= 6 then
        got = AI_Influence.HonoursAward(rec, "cmd_station", "govtour:" .. secs, "a full tour as governor of " .. secs, now) or got
    end
    if got then AI_Influence.HonoursSave(); log("AWARD governor " .. tostring(token) .. ": Station Command insignia (" .. secs .. ")") end
end

-- live: from the tracker's order_end listener (aic_tracker.lua)
function AI_Influence.HonoursOnOrderEnd(p)
    if type(p) ~= "table" then return end
    local kind, id = AI_Influence.HonoursWorkKind(p.line)
    local lifeId, lifeWhat = AI_Influence.HonoursLifelineCase(p.line, p.hostn)   -- #742
    id = id or lifeId
    if not kind and not lifeId then return end
    if type(AI_Influence._honours) ~= "table" then AI_Influence.HonoursEnsure(function() AI_Influence.HonoursOnOrderEnd(p) end) return end
    local o
    for _, x in ipairs(AI_Influence._corpsOfficers or {}) do if x.id == id then o = x end end
    if not o then return end   -- not one of the officers the Corps tracks (SETTINGS > tracking)
    if AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(o) then return end   -- CIVIL-CREW-2: civilian crew earn no navy honours
    local rec = AI_Influence.HonoursRecord(o.token)
    if not rec then return end
    rec.tally = rec.tally or {}
    local made = {}
    if kind then
        rec.tally[kind] = (tonumber(rec.tally[kind]) or 0) + 1
        made = AI_Influence.HonoursFromWork(rec, kind, today(), o.ship)
    end
    if lifeId and AI_Influence.HonoursLifeline(rec, lifeId, lifeWhat, p.hostn, today(), o.ship, p.sec) then made[#made + 1] = "lifeline" end
    AI_Influence.HonoursSave()
    for _, code in ipairs(made) do
        log("AWARD " .. tostring(o.name) .. " (" .. tostring(o.token) .. "): " .. NAME(code) .. " - " .. (kind and (kind .. " " .. rec.tally[kind]) or ("hostiles " .. tostring(p.hostn))))
        if BY[code] and BY[code].kind == "personal" and AddUITriggeredEvent then
            local ht, hb = "HONOURS - " .. tostring(o.name), tostring(o.name) .. " is awarded the " .. NAME(code) .. "."
            -- CLAUDE VOICE-ALL V6 (AGENT-WAYS)
            if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(ht, hb, "normal", "")) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = ht, body = hb, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
            end
        end
    end
end

-- live: a mission completed (#546) or a superior's commendation (#632) on this officer
AI_Influence.HONOURS_OPS = { achievementAt = 1 }
function AI_Influence.HonoursOnMerit(tok, what, fact, p)
    if type(AI_Influence._honours) ~= "table" then AI_Influence.HonoursEnsure(function() AI_Influence.HonoursOnMerit(tok, what, fact, p) end) return end
    local rec = AI_Influence.HonoursRecord(tok)
    if not rec then return end
    if AI_Influence.CorpsOutsideNavy and AI_Influence.CorpsOutsideNavy(tok) then return end   -- CIVIL-CREW-2: civilian crew earn no navy honours
    local now = today()
    rec.tally = rec.tally or {}
    local got
    -- #849 Ken: a citation "is supposed to say where they were when they got it, why they got it". These awards carried no
    -- place: the parade text read "while serving with the Fleet". Where he was, aboard what, and the battle he fought in
    -- (the same context HonoursFromService gives the service awards).
    local o
    for _, x in ipairs(AI_Influence._corpsOfficers or {}) do if x.token == tok then o = x end end
    local ctx = { sec = (p and (p.sector or p.sec)) or (o and o.sector), ship = (p and p.ship) or (o and o.ship) }
    local bt = o and AI_Influence.HonoursBattleFor and AI_Influence.HonoursBattleFor(o, now) or nil
    if bt then ctx.bn, ctx.bk, ctx.ours, ctx.theirs, ctx.sec = bt.nm, bt.k, bt.ours, bt.theirs, bt.sec or ctx.sec end
    if tostring(what) == "commended" and AI_Influence.ConfEvent then pcall(AI_Influence.ConfEvent, tok, "commended", "commend:" .. tostring(fact):sub(1, 40)) end   -- #745
    if tostring(what) == "commended" then
        rec.tally.commend = (rec.tally.commend or 0) + 1
        -- #632 commendations are for combat-veterancy crossings: a "V"
        if AI_Influence.HonoursAward(rec, "commendation", "commend:" .. rec.tally.commend, tostring(fact or "commended by his superior"), now, { v = true, ctx = ctx }) then got = "commendation" end
    else
        rec.tally.ops = (rec.tally.ops or 0) + 1
        if rec.tally.ops == AI_Influence.HONOURS_OPS.achievementAt then
            if AI_Influence.HonoursAward(rec, "achievement", "op:" .. rec.tally.ops, "first operation completed"
                .. (p and p.ship and (" with the " .. tostring(p.ship)) or ""), now, { ctx = ctx }) then got = "achievement" end
        end
    end
    AI_Influence.HonoursSave()
    if got then
        log("AWARD " .. tostring(p and p.who) .. ": " .. NAME(got))
        if AddUITriggeredEvent then
            local ht = "HONOURS - " .. tostring(p and p.who or "an officer")
            local hb = tostring(p and p.who or "An officer") .. " is awarded the " .. NAME(got) .. ((got == "commendation") and " with the V device" or "") .. "."
            -- CLAUDE VOICE-ALL V6 (AGENT-WAYS)
            if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(ht, hb, "normal", "")) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = ht, body = hb, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
            end
        end
    end
end

AI_Influence.HonoursEnsure()
log("aic_honours.lua loaded (" .. #AI_Influence.HONOURS .. " honours)")
