-- aic_government_board.lua - GB1 GOVERNMENT, the facts (the approved GOVERNMENT canvas, UI-CANVAS-9 / DEC-100, Ken 2026-11-04:
-- "I approve the governance board"; slice GB1 "the tab and your territory" of the Government UI spec). PURE: no engine read,
-- no store write. Everything comes from Codex's read-only getter A.GovernmentLine(realm) (contract: Agent Board, GB1 row):
--   line.realm      { id, name, ruler }
--   line.available  { units, governors, log, ... }   false or missing = "not available yet", never zero
--   line.units      { { kind = "sector" | "holding", sector, sectorName, system, systemName, owner, ownerName,
--                       stations = { { id, name } }, governor = nil | { token, seed, name, since }, lastReview = nil | t } }
--   line.log        { { t, text } } (only when available.log)
--   line.rev        a fingerprint: the board redraws only when it changes
-- The board draws only what the getter states. Counts are taken over the same units the rows show (one rule for both). The
-- size word follows owned sectors: HOLDINGS 0 / TERRITORY 1-4 / DOMINION 5+ (a display word, not an office opening).
-- govboardgate drives every function here with the spec's fixtures (ken_today, a mid realm) and planted probes.
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][GOVB] " .. tostring(m)) end end

-- SETTINGS > POLITICAL > GOVERNMENT > THE BOARD (aic_hub rows gb_refresh / gb_sectors; aic_tune keys)
A.GOVB = A.GOVB or {}
if A.GOVB.duties == nil then A.GOVB.duties = true end   -- CLAUDE GB3 p_officeDuties: ON by default
if A.GOVB.refresh == nil then A.GOVB.refresh = 10 end   -- seconds between looks for a change; 0 = WHEN OPENED
if A.GOVB.sectors == nil then A.GOVB.sectors = 2 end    -- 1 ALL / 2 BY SYSTEM, FOLDED / 3 ONLY WHERE YOU ARE NEEDED

local function str(v, d) if v == nil or v == "" then return d end; return tostring(v) end

-- CLAUDE GB1 (batch 383): Codex's GovernmentLine (aic_governor.lua 15e44ec) states the realm as sectors + holdings + counts; the board
-- reads units. Pure mapping, nothing invented: a sector's stations are NAMED only where the getter names them (holdings) and COUNTED
-- from its station_count; several governors in one sector read as governed (never as direct rule); a missing registry stays
-- "not available yet". Shape: realm { id, name, size }, available { sectors, governors, ... }, sectors { { id, name, system_id, system,
-- owner, kind, station_count, governors = { { token, name, station_id } }, governor, rule, last_review } }, holdings { station rows }.
local function facName(id)
    if id == nil or id == "" then return nil end
    if A.FactionName then local ok, n = pcall(A.FactionName, id); if ok and type(n) == "string" and n ~= "" then return n end end
    local gfd = rawget(_G, "GetFactionData")
    if gfd then local ok, n = pcall(gfd, id, "name"); if ok and type(n) == "string" and n ~= "" then return n end end
    return nil
end
-- the token is "npc" .. seed with a leading minus written "m" (aic_governor onTerritory)
local function seedOf(token) local t = tostring(token or ""):match("^npc(.+)$"); return t and (t:gsub("^m", "-")) or nil end
A.GovSeedOf = seedOf
function A.GovLineAdapt(line)
    if type(line) ~= "table" or line.units ~= nil or type(line.sectors) ~= "table" then return line end
    local av = type(line.available) == "table" and line.available or {}
    local out = { realm = line.realm, available = {}, log = line.log, units = {} }
    for k, v in pairs(av) do out.available[k] = v end
    out.available.units = av.sectors == true
    local named = {}
    for _, st in ipairs(type(line.holdings) == "table" and line.holdings or {}) do
        if type(st) == "table" and st.sector_id ~= nil then
            local l = named[st.sector_id] or {}
            l[#l + 1] = { id = st.id, name = st.name }
            named[st.sector_id] = l
        end
    end
    for _, r in ipairs(line.sectors) do
        if type(r) == "table" then
            local govs = type(r.governors) == "table" and r.governors or {}
            local g = type(r.governor) == "table" and r.governor or govs[1]
            local gov = nil
            if type(g) == "table" and g.name then
                gov = { token = g.token, seed = seedOf(g.token), name = (#govs > 1) and (tostring(g.name) .. " (+" .. (#govs - 1) .. " more)") or g.name,
                        station = (type(g.station) == "string" and g.station ~= "") and g.station or nil }   -- GOV-HAIL-1: a station manager's own station
            end
            out.units[#out.units + 1] = { kind = (r.kind == "holding") and "holding" or "sector", sector = r.id, sectorName = r.name,
                system = r.system_id, systemName = r.system, owner = r.owner, ownerName = facName(r.owner),
                stations = named[r.id] or {}, stationCount = tonumber(r.station_count), governor = gov,
                lastReview = (tonumber(r.last_review) and tonumber(r.last_review) >= 0) and tonumber(r.last_review) or nil }
        end
    end
    return out
end

-- the getter, safely; nil when it is not there (the tab is then not listed at all)
function A.GovLineRead(realm)
    if type(A.GovernmentLine) ~= "function" then return nil end
    local ok, line = pcall(A.GovernmentLine, realm or "player")
    if not ok then log("GovernmentLine failed: " .. tostring(line)); return nil end
    return type(line) == "table" and A.GovLineAdapt(line) or nil
end

-- is this fact available? (false or missing = not available yet)
local function avail(line, k) return type(line.available) == "table" and line.available[k] == true end
A.GovAvail = avail

function A.GovSizeWord(owned)
    owned = tonumber(owned) or 0
    if owned >= 5 then return "DOMINION" elseif owned >= 1 then return "TERRITORY" end
    return "HOLDINGS"
end

-- one unit, tidied: the row and the file read the same facts
local function unitOf(u, govOn)
    local stations = type(u.stations) == "table" and u.stations or {}
    local gov = (govOn and type(u.governor) == "table" and u.governor.name) and u.governor or nil
    local kind = (u.kind == "holding") and "holding" or "sector"
    return {
        key = str(u.sector, str(u.sectorName, "?")), kind = kind, name = str(u.sectorName, "an unnamed sector"),
        system = str(u.system, str(u.sectorName, "?")), systemName = str(u.systemName, str(u.sectorName, "")),
        owner = u.owner, ownerName = str(u.ownerName, "another realm"), stations = stations, nst = tonumber(u.stationCount) or #stations,
        gov = gov, direct = govOn and gov == nil, lastReview = u.lastReview,
    }
end

-- KIND as the canvas words it
function A.GovKindText(u)
    if u.kind == "holding" then return "HOLDING - " .. u.ownerName .. " space" end
    return "SECTOR GOVERNMENT"
end

-- GOVERNED BY: the governor, DIRECT RULE, or not available yet (an unread registry is never "direct rule")
function A.GovByText(u, govOn)
    if not govOn then return "not available yet" end
    if u.gov then return "Governor " .. str(u.gov.name, "?") end
    return "DIRECT RULE"
end

-- LAST REVIEW: how long ago, AWAITING REVIEW for a governed unit never reviewed, "-" under direct rule
function A.GovReviewText(u, now)
    if not u.gov then return "-" end
    local t = tonumber(u.lastReview)
    if not t then return "AWAITING REVIEW" end
    local h = math.max(0, ((tonumber(now) or t) - t) / 3600)
    if A.TimeAgo then return A.TimeAgo(h) end
    return math.floor(h) .. " h ago"
end

-- the board's facts. ctx: { now = game seconds, silenced = { [key] = stamp }, folded = { [system] = true } }
function A.GovBoard(line, ctx)
    ctx = ctx or {}
    if type(line) ~= "table" then return nil end
    local govOn = avail(line, "governors")
    local unitsOn = avail(line, "units") and type(line.units) == "table"
    local realm = type(line.realm) == "table" and line.realm or {}
    local B = { realmName = str(realm.name, "Your realm"), ruler = str(realm.ruler, ""), unitsOn = unitsOn, govOn = govOn,
                units = {}, rows = {}, standing = {}, log = {}, logOn = avail(line, "log") and type(line.log) == "table" }
    local owned, holdings, governors, direct = 0, 0, 0, 0
    local systems, sysOrder = {}, {}
    if unitsOn then
        for _, raw in ipairs(line.units) do
            if type(raw) == "table" then
                local u = unitOf(raw, govOn)
                B.units[#B.units + 1] = u
                if u.kind == "sector" then owned = owned + 1 else holdings = holdings + 1 end
                if u.gov then governors = governors + 1 elseif u.direct then direct = direct + 1 end
                if not systems[u.system] then systems[u.system] = { name = u.systemName, units = {} }; sysOrder[#sysOrder + 1] = u.system end
                local su = systems[u.system].units
                su[#su + 1] = u
            end
        end
    end
    B.owned, B.holdings, B.governors, B.direct, B.nsystems = owned, holdings, governors, direct, #sysOrder
    B.size = A.GovSizeWord(owned)
    B.ladder = { { w = "HOLDINGS", on = B.size == "HOLDINGS" }, { w = "TERRITORY", on = B.size == "TERRITORY" }, { w = "DOMINION", on = B.size == "DOMINION" } }
    if B.size == "HOLDINGS" then B.toBecome = "TO BECOME A TERRITORY: own a sector (you: 0)"
    elseif B.size == "TERRITORY" then B.toBecome = "TO BECOME A DOMINION: own 5 sectors (you: " .. owned .. ")" end
    -- the ribbon: a cell is drawn only when its fact is fed (GB1: governors, holdings, direct rule; sectors, systems)
    local na = "not available yet"
    B.ribbon = {
        { { k = "GOVERNORS", v = govOn and tostring(governors) or "-", why = govOn and "Your sectors and holdings with a governor." or na },
          { k = "HOLDINGS", v = unitsOn and tostring(holdings) or "-", why = unitsOn and "Your stations in other realms' sectors, one per sector." or na },
          { k = "DIRECT RULE", v = (unitsOn and govOn) and tostring(direct) or "-", why = (unitsOn and govOn) and "Places with no governor: their ships and needs come to you." or na } },
        { { k = "SECTORS", v = unitsOn and tostring(owned) or "-", why = unitsOn and "Sectors you own." or na },
          { k = "SYSTEMS", v = unitsOn and tostring(#sysOrder) or "-", why = unitsOn and "Systems where you own a sector or keep a station." or na } },
    }
    -- STANDING: direct rule is a standing state, not a decision - shown once, never counted in ORDERS OF THE DAY
    local dr = {}
    for _, u in ipairs(B.units) do
        if u.direct then
            local stamp = u.key .. "|" .. u.nst
            if not (ctx.silenced and ctx.silenced[u.key] == stamp) then dr[#dr + 1] = u end
        end
    end
    if #dr > 0 then
        local names = {}
        for i, u in ipairs(dr) do if i <= 4 then names[#names + 1] = u.name end end
        local more = (#dr > 4) and (" and " .. (#dr - 4) .. " more") or ""
        local word = (#dr == 1) and ((dr[1].kind == "holding") and "1 holding" or "1 sector")
            or (#dr .. " places")
        B.standing[#B.standing + 1] = { text = word .. " under direct rule: " .. table.concat(names, ", ") .. more .. ".", units = dr }
    end
    -- the rows (gb_sectors): ALL flat; BY SYSTEM, FOLDED (a system of 2+ is a heading, folded unless opened); ONLY WHERE NEEDED
    local mode
    mode = tonumber(ctx.mode or A.GOVB.sectors) or 2   -- read at every draw: SETTINGS takes effect at once
    for _, sid in ipairs(sysOrder) do
        local s = systems[sid]
        local shown = {}
        for _, u in ipairs(s.units) do if mode ~= 3 or u.direct then shown[#shown + 1] = u end end
        if #shown > 0 then
            if mode == 2 and #s.units >= 2 then
                local open = ctx.folded and ctx.folded[sid] == false
                local held = #s.units
                B.rows[#B.rows + 1] = { group = true, system = sid, open = open,
                    text = string.upper(s.name) .. " - you are in " .. held .. " sector(s) here" }
                if open then for _, u in ipairs(shown) do B.rows[#B.rows + 1] = { unit = u, indent = true } end end
            else
                for _, u in ipairs(shown) do B.rows[#B.rows + 1] = { unit = u } end
            end
        end
    end
    if B.logOn then
        local n = 0
        for i = #line.log, 1, -1 do
            local e = line.log[i]
            if type(e) == "table" and e.text then n = n + 1; B.log[#B.log + 1] = e; if n >= 40 then break end end
        end
    end
    return B
end

-- the right panel's file for one unit (nil = nothing picked)
function A.GovFile(B, key, now)
    if not (B and key) then return nil end
    local u
    for _, x in ipairs(B.units) do if x.key == key then u = x; break end end
    if not u then return nil end
    local F = { head = ((u.kind == "holding") and ("HOLDING - " .. string.upper(u.name)) or (string.upper(u.name) .. " - SECTOR GOVERNMENT")),
                sub = (u.kind == "holding") and (u.ownerName .. " space") or ("in " .. u.systemName), facts = {}, unit = u }
    if not B.govOn then
        F.state, F.stateText = "UNKNOWN", "Who governs here is not available yet."
    elseif u.gov then
        F.state, F.stateText = "GOVERNED", "Governor " .. str(u.gov.name, "?") .. " answers to you for your stations here."
        F.facts[#F.facts + 1] = { k = "LAST REVIEW", v = A.GovReviewText(u, now) }
        F.hail = (u.gov.seed ~= nil and u.gov.seed ~= "") and { seed = u.gov.seed, name = u.gov.name, station = u.gov.station } or nil
    else
        F.state, F.stateText = "DIRECT RULE", "Nobody governs your stations here. Their ships and needs come to you."
        -- 754 GOV-HAIL-2 (live 753: the file said "hail a manager of yours who works here" and offered no way to): the managers
        -- you could appoint, each hailed at their own station (md Station_hail finds an owned station by its code)
        F.managers, F.sectorName = {}, str(u.name, "this sector")
        for _, st in ipairs(u.stations) do
            if #F.managers < 4 and type(st) == "table" and str(st.id, "") ~= "" then
                F.managers[#F.managers + 1] = { station = str(st.id, ""), name = str(st.name, "a station") }
            end
        end
    end
    local names = {}
    for i, s in ipairs(u.stations) do if i <= 6 and type(s) == "table" then names[#names + 1] = str(s.name, "a station") end end
    F.facts[#F.facts + 1] = { k = "YOUR STATIONS HERE", v = tostring(u.nst) .. ((#names > 0) and (" - " .. table.concat(names, ", ")) or "") }
    -- CLAUDE 662 GOV-STEWARD-1: what each of your stations here needs, as the game itself judges it (aic_steward.lua). Nothing
    -- is drawn while "Governors watch your stations" is off or the stations could not be read.
    if A.GovStationPicture and A.StewardFileRows then
        local okp, pic = pcall(A.GovStationPicture, nil, { u.name })
        if okp and type(pic) == "table" and pic.available == true and (tonumber(pic.total) or 0) > 0 then
            F.needs = A.StewardFileRows(pic)
            F.needsBad = (tonumber(pic.troubled) or 0) > 0
            F.needsHead = F.needsBad and "WHAT YOUR STATIONS NEED" or ((#F.needs > 0) and "YOUR STATIONS - NOTHING PRESSING" or "YOUR STATIONS - NOTHING RAISED")
        elseif okp and type(pic) == "table" and pic.incomplete == true then
            -- 663: a station, or one of its readings, could not be read - said, never drawn as a shorter or cleaner list
            F.needs, F.needsBad, F.needsHead = {}, true, "YOUR STATIONS - NOT ALL COULD BE READ"
        end
    end
    return F
end

-- one fingerprint for "did anything change?" (the getter's own, or one built from what the board draws)
function A.GovFingerprint(line)
    if type(line) ~= "table" then return "none" end
    if line.rev ~= nil then return tostring(line.rev) end
    local parts = {}
    for _, u in ipairs(type(line.units) == "table" and line.units or {}) do
        if type(u) == "table" then
            parts[#parts + 1] = str(u.sector, "?") .. ":" .. str(u.kind, "?") .. ":" .. (type(u.governor) == "table" and str(u.governor.name, "") or "")
                .. ":" .. tostring(tonumber(u.stationCount) or (type(u.stations) == "table" and #u.stations) or 0) .. ":" .. tostring(u.lastReview or "")
        end
    end
    return table.concat(parts, ";") .. "|log" .. tostring(type(line.log) == "table" and #line.log or 0)
end

-- ================================================================ CLAUDE GB2 (DEC-100 slice GB2, batch 436)
-- Other realms as you know them, on Codex's GB2 read (aic_governor.lua): A.GovernmentRealms() -> { { id, name } } (yours first, then
-- what "Realms you can open" admits) and A.GovernmentLine(id) -> realm, available { sectors, institution, public_record, last_act,
-- contacts, agent_reports }, sectors { { id, name, system } } (only what your map shows), institution { head, source = "LAW" },
-- last_act { action, issuer, target, source = "DISPATCH", headline, statement, hour }, contacts { { token, name, role, post, at,
-- source = "MET" } }, agent_reports { { statement, hour, confidence, disputed, source = "AGENT REPORT" } }. Pure: every cell says
-- what is known, "not known" or "not available yet" - an unseen sector is never counted, a person never named from a report.

-- the realms to pick from (nil when the getter is not there; then the board is GB1 only)
function A.GovRealmList()
    if type(A.GovernmentRealms) ~= "function" then return nil end
    local ok, rows = pcall(A.GovernmentRealms)
    if not ok or type(rows) ~= "table" then return nil end
    local out = {}
    for _, r in ipairs(rows) do
        if type(r) == "table" and type(r.id) == "string" and r.id ~= "" then
            out[#out + 1] = { id = r.id, name = (r.id == "player") and "YOUR REALM" or str(r.name, facName(r.id) or "a realm you know") }
        end
    end
    return out
end

local ROLE_WORDS = { manager = "station manager", ["faction representative"] = "representative", captain = "captain" }
local function agoH(hoursAgo)
    hoursAgo = math.max(0, tonumber(hoursAgo) or 0)
    if A.TimeAgo then return A.TimeAgo(hoursAgo) end
    return math.floor(hoursAgo + 0.5) .. " h ago"
end

-- pure: one foreign realm's line -> what the board draws. o = { now = game seconds, abroad = 1 WHAT YOU KNOW | 0 PUBLIC RECORD ONLY }
function A.GovAbroadFacts(line, o)
    if type(line) ~= "table" or type(line.realm) ~= "table" then return nil end
    o = o or {}
    local nowS = tonumber(o.now) or 0
    local nowH = nowS / 3600
    local av = type(line.available) == "table" and line.available or {}
    local id = str(line.realm.id, "?")
    local F = { id = id, name = str(line.realm.name, facName(id) or "this realm") }
    -- the public institution, from the realm's own law
    if av.institution == true and type(line.institution) == "table" and str(line.institution.head, "") ~= "" then
        F.head = "By its own law it answers to " .. tostring(line.institution.head) .. "."   -- batch 437 (live 436): the law term may name an institution ("the Federal Presidency"), not a title
    else
        F.head = "How it is governed is not on the public record you hold."
    end
    -- the map you have seen: sectors grouped by system, nothing counted that you have not seen
    F.sectors = {}
    local systems = {}
    if av.sectors == true and type(line.sectors) == "table" then
        for _, s in ipairs(line.sectors) do
            if type(s) == "table" and str(s.name, "") ~= "" then
                local sys = str(s.system, "")
                -- live 1108b441: "Argon Prime | Argon Prime" - the system is named only when it differs from the sector
                F.sectors[#F.sectors + 1] = { name = tostring(s.name), system = sys,
                                              where = (sys ~= "" and sys ~= tostring(s.name)) and ("in " .. sys) or "" }
                if sys ~= "" then systems[sys] = true end
            end
        end
        table.sort(F.sectors, function(a, b) if a.system ~= b.system then return a.system < b.system end return a.name < b.name end)
    end
    local nsys = 0
    for _ in pairs(systems) do nsys = nsys + 1 end
    F.sectorLine = (#F.sectors > 0)
        and (#F.sectors .. " sector" .. ((#F.sectors == 1) and "" or "s") .. " on your map, in " .. nsys .. " system" .. ((nsys == 1) and "" or "s")
            .. " - only what you have seen")
        or "Its territory is unknown to you: none of its sectors is on your map."
    -- the last thing its council did in public (the DISPATCH the galaxy read)
    if av.last_act == true and type(line.last_act) == "table" then
        local a = line.last_act
        local h = tonumber(a.hour)
        F.act = { headline = str(a.headline, "A public act of its council"), statement = str(a.statement, ""),
                  when = h and agoH(nowH - h) or "", source = str(a.source, "DISPATCH") }
    elseif av.public_record == true then
        F.actNone = "Its council has done nothing in public that is on record."
    else
        F.actNone = "The public record is not available yet."
    end
    -- what you know that the galaxy does not: people you met in person, your agents' reports
    local abroad = tonumber(o.abroad)
    F.publicOnly = (abroad == 0)
    F.met, F.reports = {}, {}
    if av.contacts == true and type(line.contacts) == "table" then
        for _, c in ipairs(line.contacts) do
            if type(c) == "table" and str(c.name, "") ~= "" then
                local role = ROLE_WORDS[tostring(c.role or "")] or str(c.role, "")
                F.met[#F.met + 1] = { name = tostring(c.name), what = role .. ((str(c.post, "") ~= "") and (", " .. tostring(c.post)) or ""),
                                      when = tonumber(c.at) and ("met " .. agoH((nowS - tonumber(c.at)) / 3600)) or "met", token = c.token }
            end
        end
        F.metNone = (#F.met == 0) and "You have met none of its people in person." or nil
    else
        F.metNone = F.publicOnly and "Your setting shows the public record only." or "Who you have met is not available yet."
    end
    if av.agent_reports == true and type(line.agent_reports) == "table" then
        for _, r in ipairs(line.agent_reports) do
            if type(r) == "table" and str(r.statement, "") ~= "" then
                local h = tonumber(r.hour)
                F.reports[#F.reports + 1] = { text = tostring(r.statement), conf = str(r.confidence, ""), disputed = r.disputed == true,
                                              when = h and agoH(nowH - h) or "" }
            end
        end
        F.reportsNone = (#F.reports == 0) and "Your agents have reported nothing political about it." or nil
    else
        F.reportsNone = F.publicOnly and "Your setting shows the public record only." or "Your agents' reports are not available yet."
    end
    return F
end

-- one fingerprint for a foreign line (the hub redraws only when it changes)
function A.GovAbroadFingerprint(line)
    if type(line) ~= "table" then return "none" end
    local av = type(line.available) == "table" and line.available or {}
    local la = type(line.last_act) == "table" and line.last_act or {}
    return table.concat({ str(type(line.realm) == "table" and line.realm.id, "?"), tostring(type(line.sectors) == "table" and #line.sectors or -1),
        tostring(av.institution), str(la.headline, ""), tostring(la.hour), tostring(type(line.contacts) == "table" and #line.contacts or -1),
        tostring(type(line.agent_reports) == "table" and #line.agent_reports or -1), tostring(av.contacts), tostring(av.agent_reports) }, "|")
end

-- CLAUDE 914 TRAFFIC-CONTROL-1 S2 (Ken 2026-11-28: contraband is declared in conversation, to the right people): THE LAW,
-- from Gemini's read-only A.LawsView(realm) (contract row 2026-11-28). Pure: view -> { {text, tone} } lines; tone is
-- 'value' | 'soft' | 'label'. Wares and people both; repealed laws are not listed; newest first. No getter or
-- available=false -> one plain line, never an empty heading.
function A.GovLawLines(view, nowHours)
    local out = {}
    local function add(t, tone) out[#out + 1] = { text = t, tone = tone } end
    if type(view) ~= "table" or view.available == false or type(view.laws) ~= "table" then
        add("  Your laws are not available yet.", "label")
        return out
    end
    local live = {}
    for _, l in ipairs(view.laws) do if type(l) == "table" and l.active ~= false then live[#live + 1] = l end end
    table.sort(live, function(a, b) return (tonumber(a.at) or 0) > (tonumber(b.at) or 0) end)
    if #live == 0 then
        add("  Nothing is banned in your space. Tell a governor or your admiral what to ban, and it becomes law.", "label")
        return out
    end
    for _, l in ipairs(live) do
        local what = str(l.what, "")
        if what == "" then what = (l.kind == "person" and type(l.person) == "table") and str(l.person.name, "a person") or "contraband" end
        local where = (str(l.where, "realm") == "realm") and "all your space" or str(l.where, "?")
        add("  " .. (l.kind == "person" and "WANTED: " or "BANNED: ") .. what .. " - " .. where, "value")
        local bits = {}
        if str(l.by, "") ~= "" then bits[#bits + 1] = "declared by " .. str(l.by, "") end
        local at = tonumber(l.at)
        if at and nowHours and A.TimeAgo then bits[#bits + 1] = A.TimeAgo(math.max(0, nowHours - at / 3600)) end
        if #bits > 0 then add("    " .. table.concat(bits, ", "), "soft") end
    end
    return out
end

-- CLAUDE WORKFORCE-MIGRATION-1 UI (929): WORKERS in A PLACE YOU HOLD, from A.WorkforceSector(name) (Gemini's getter; fog of war
-- inside it). view nil / not available -> nil (draw nothing). Returns { head, tone, lines = { {text, tone} } }.
local WF_TONE = { thriving = "good", steady = "label", strained = "warn", bleeding = "bad" }
function A.GovWorkforceLines(view)
    if type(view) ~= "table" or view.available ~= true then return nil end
    local band = tostring(view.band or "steady")
    local out = { head = "WORKERS - " .. string.upper(band) .. " (appeal " .. tostring(math.floor(tonumber(view.appeal) or 0)) .. " of 100)",
                  tone = WF_TONE[band] or "label", lines = {} }
    local function add(text, tone) out.lines[#out.lines + 1] = { text = "  " .. text, tone = tone or "label" } end
    if tostring(view.policyLabel or "") ~= "" then
        add("Policy: " .. tostring(view.policyLabel) .. ((tostring(view.policyBy or "") ~= "") and (" - set by " .. tostring(view.policyBy)) or ""))
    end
    local mIn, mOut = math.floor(tonumber(view.monthIn) or 0), math.floor(tonumber(view.monthOut) or 0)
    if mIn > 0 or mOut > 0 then
        add("This month: " .. mIn .. ((mIn == 1) and " worker arrived, " or " workers arrived, ") .. mOut .. " left", (mOut > mIn) and "warn" or "label")
    end
    local push = {}
    if view.war == true then push[#push + 1] = "war" end
    if view.plague == true then push[#push + 1] = "plague" end
    local h = math.floor(tonumber(view.hostiles) or 0)
    if h > 0 then push[#push + 1] = h .. ((h == 1) and " hostile ship" or " hostile ships") end
    if #push > 0 then add("Driving them away: " .. table.concat(push, ", "), "warn") end
    local free = math.floor(tonumber(view.freeCap) or 0)
    -- live 932: freeCap counts every station in the sector, not only yours
    if free > 0 then add("Room for " .. free .. " more in the sector's habitats") end
    return out
end

log("aic_government_board.lua loaded")
