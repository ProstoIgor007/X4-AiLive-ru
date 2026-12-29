-- aic_sector_roles.lua - SPEC-SECTOR-ROLES-1 (Slice S1, GEMINI): deterministic per-realm sector roles
-- (Critical / Contested / Border / Core), updated incrementally by MD work-spread (1 sector/sec)
-- and immediately on sector ownership flips, with fog-of-war filtering and role-aware doctrine helpers.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(msg)
    if DebugError then DebugError("[AICHAT][SECROLES] " .. tostring(msg)) end
end

local STORE_TOKEN = "__aic_sector_roles__"
local STORE_V = 1
local ROLES = { "critical", "contested", "border", "core" }
local ROLE_TITLE = { critical = "Critical", contested = "Contested", border = "Border", core = "Core" }
local RANK_ORDER = {
    ensign = 1, ltjg = 1, lieutenant = 2, lt = 2,
    lieutenant_commander = 3, lcdr = 3, commander = 4, cdr = 4,
    captain = 5, capt = 5,
    commodore = 6, cdre = 6,
    rear_admiral = 7, ["rear admiral"] = 7, radm = 7,
    vice_admiral = 8, ["vice admiral"] = 8, vadm = 8,
    admiral = 9, adm = 9,
}

A._sectorRoles = A._sectorRoles or { v = STORE_V, gen = 0, t = 0, bySec = {}, byMacro = {}, lastFlip = nil }
A._sectorRolesHydrated = A._sectorRolesHydrated or false
A._sectorRolesLoaded = A._sectorRolesLoaded or (A.LoadCard == nil)

local function normSec(s)
    s = tostring(s or ""):lower():gsub("[%.!;,]+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("^the ", ""):gsub("%s+sector$", "")
    return s
end

local function normFac(f)
    return tostring(f or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
end

local function parseKVs(raw)
    if type(raw) == "table" then return raw end
    local out = {}
    local s = tostring(raw or "")
    for part in s:gmatch("[^|]+") do
        local k, v = part:match("^([^=]+)=(.*)$")
        if k then out[k] = v end
    end
    return out
end

local function cloneEntry(fac, r, rec)
    return {
        fac = fac,
        role = r.role,
        yard = r.yard == true,
        wharf = r.wharf == true,
        contested = r.contested == true,
        border = r.border == true,
        known = rec.known == true,
        owner = rec.owner or "",
        macro = rec.macro or "",
        name = rec.name or "",
        t = tonumber(rec.t) or 0,
    }
end

local function rebuildMacroIndex()
    local st = A._sectorRoles
    st.byMacro = {}
    for k, rec in pairs(st.bySec or {}) do
        if type(rec) == "table" and type(rec.macro) == "string" and rec.macro ~= "" then
            st.byMacro[rec.macro:lower()] = k
        end
    end
end

local function saveSt()
    if not (A.StoreCard and A.NewCard) then return end
    if not A._sectorRolesLoaded then A._sectorRolesSavePending = true; return end
    A._sectorRolesSavePending = nil
    local st = A._sectorRoles
    local card = A.NewCard()
    card.v = STORE_V
    card.gen = tonumber(st.gen) or 0
    card.t = tonumber(st.t) or 0
    card.bySec = {}
    for k, rec in pairs(st.bySec or {}) do
        if type(rec) == "table" and type(rec.facs) == "table" and next(rec.facs) ~= nil then
            local fcopy = {}
            for fid, e in pairs(rec.facs) do
                fcopy[fid] = {
                    role = e.role,
                    yard = e.yard == true,
                    wharf = e.wharf == true,
                    contested = e.contested == true,
                    border = e.border == true,
                }
            end
            card.bySec[k] = {
                name = rec.name,
                macro = rec.macro,
                owner = rec.owner,
                known = rec.known == true,
                t = tonumber(rec.t) or 0,
                gen = tonumber(rec.gen) or 0,
                facs = fcopy,
            }
        end
    end
    A.StoreCard(STORE_TOKEN, card)
end

local function hydrateSt()
    if A._sectorRolesHydrated or not A.LoadCard then return end
    A._sectorRolesHydrated = true
    A.LoadCard(STORE_TOKEN, function(card)
        A._sectorRolesLoaded = true
        if type(card) == "table" and type(card.bySec) == "table" then
            local st = A._sectorRoles
            st.bySec = st.bySec or {}
            for k, rec in pairs(card.bySec) do
                if type(rec) == "table" and not st.bySec[k] and type(rec.facs) == "table" then
                    st.bySec[k] = {
                        name = tostring(rec.name or k),
                        macro = tostring(rec.macro or ""),
                        owner = tostring(rec.owner or ""),
                        known = rec.known == true,
                        t = tonumber(rec.t) or 0,
                        gen = tonumber(rec.gen) or 0,
                        facs = rec.facs,
                    }
                end
            end
            if (tonumber(st.gen) or 0) == 0 then st.gen = tonumber(card.gen) or 0 end
            if (tonumber(st.t) or 0) == 0 then st.t = tonumber(card.t) or 0 end
            rebuildMacroIndex()
        end
        if A._sectorRolesSavePending then saveSt() end
    end)
end

pcall(hydrateSt)

function A.SectorRolesHydrate()
    hydrateSt()
end

function A.SectorRolesReset()
    A._sectorRoles = { v = STORE_V, gen = 0, t = 0, bySec = {}, byMacro = {}, lastFlip = nil }
    A._sectorRolesHydrated = false
    A._sectorRolesLoaded = (A.LoadCard == nil)
    A._sectorRolesSavePending = nil
end

function A.SectorRolesSave()
    saveSt()
end

function A.SectorRolesOnBegin(params)
    if not A._sectorRolesHydrated then pcall(hydrateSt) end
    local q = parseKVs(params)
    local st = A._sectorRoles
    st.activeGen = tonumber(q.gen) or (tonumber(st.gen) or 0) + 1
    st.activeTotal = tonumber(q.total) or 0
    st.activeSeen = 0
    st.activeKeys = {}
end

local function parseEntries(raw)
    local facs = {}
    local s = tostring(raw or "")
    for item in s:gmatch("[^%^]+") do
        local fid, role, y, w, c, b = item:match("^([^~]+)~([^~]+)~([01])~([01])~([01])~([01])$")
        if fid and ROLE_TITLE[role] then
            facs[normFac(fid)] = {
                role = role,
                yard = (y == "1"),
                wharf = (w == "1"),
                contested = (c == "1"),
                border = (b == "1"),
            }
        end
    end
    return facs
end

function A.SectorRolesOnSector(params)
    local q = parseKVs(params)
    local name = tostring(q.sec or "")
    local macro = tostring(q.macro or "")
    local key = normSec(name)
    if key == "" and macro ~= "" then key = macro:lower() end
    if key == "" then return false end
    local gen = tonumber(q.gen) or 0
    local t = tonumber(q.t) or 0
    local st = A._sectorRoles
    local prev = st.bySec[key]
    -- Preserve gen=0 for immediate flip scans (protected from pass pruning until the sector is rescanned with gen>0)
    local keepGen = gen
    local facs = type(q.entries) == "table" and q.entries or parseEntries(q.entries)
    st.bySec[key] = {
        name = name ~= "" and name or (prev and prev.name) or key,
        macro = macro,
        owner = normFac(q.owner or ""),
        known = (tostring(q.known or "0") == "1" or q.known == true),
        t = t,
        gen = keepGen,
        facs = facs,
    }
    if macro ~= "" then st.byMacro[macro:lower()] = key end
    if gen > 0 and st.activeGen == gen then
        st.activeKeys = st.activeKeys or {}
        if not st.activeKeys[key] then
            st.activeKeys[key] = true
            st.activeSeen = (tonumber(st.activeSeen) or 0) + 1
        end
    end
    if gen == 0 then saveSt() end
    return true
end

function A.SectorRolesOnDone(params)
    local q = parseKVs(params)
    local gen = tonumber(q.gen) or 0
    local t = tonumber(q.t) or 0
    local st = A._sectorRoles
    if gen > 0 then
        local doneCount = tonumber(q.count) or 0
        local expected = math.max(tonumber(st.activeTotal) or 0, doneCount)
        local seen = tonumber(st.activeSeen) or 0
        local minSeen = (expected <= 5) and expected or math.max(1, math.floor(expected * 0.85))
        local canPrune = (st.activeGen == gen and expected > 0 and seen >= minSeen)
        if canPrune then
            for k, rec in pairs(st.bySec or {}) do
                if (tonumber(rec.gen) or 0) > 0 and tonumber(rec.gen) ~= gen then
                    st.bySec[k] = nil
                end
            end
        else
            log("pass gen=" .. tostring(gen) .. " incomplete in this UI session (activeGen="
                .. tostring(st.activeGen) .. " seen=" .. tostring(seen) .. "/" .. tostring(expected)
                .. ") - keeping existing sector roles")
        end
        st.gen = gen
    end
    st.activeGen = nil
    st.activeTotal = nil
    st.activeSeen = nil
    st.activeKeys = nil
    if t > (tonumber(st.t) or 0) then st.t = t end
    rebuildMacroIndex()
    saveSt()
end

function A.SectorRoleFlipImpact(oldFac, newFac, sectorName)
    local oldId = normFac(oldFac)
    local newId = normFac(newFac)
    if oldId == "" then return nil end
    local r = A.SectorRoleInfo(oldId, sectorName)
    if not r then return nil end
    if r.role == "critical" then
        local asset = (r.yard and r.wharf and " (shipyard and wharf)")
            or (r.yard and " (shipyard)") or (r.wharf and " (wharf)") or ""
        return {
            severity = "headline",
            role = "critical",
            sector = r.name,
            old = oldId,
            new = newId,
            text = oldId .. " lost Critical sector " .. r.name .. asset .. ".",
        }
    end
    return {
        severity = "dispatch",
        role = r.role,
        sector = r.name,
        old = oldId,
        new = newId,
        text = oldId .. " lost " .. tostring(ROLE_TITLE[r.role] or r.role) .. " sector " .. r.name .. ".",
    }
end

function A.SectorRolesOnFlip(params)
    local q = parseKVs(params)
    local impact = A.SectorRoleFlipImpact(q.old or "", q.new or "", q.sec or "")
    A._sectorRoles.lastFlip = impact
    if impact then
        log("flip " .. impact.severity .. ": " .. impact.text)
    end
    return impact
end

local function findRecord(sector)
    local st = A._sectorRoles
    local bySec = st and st.bySec or {}
    local key = normSec(sector)
    if key ~= "" and bySec[key] then return bySec[key] end
    local mkey = tostring(sector or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if mkey ~= "" and st.byMacro and st.byMacro[mkey] then
        return bySec[st.byMacro[mkey]]
    end
    return nil
end

function A.SectorRoleInfo(fac, sector)
    local fid = normFac(fac)
    if fid == "" then return nil end
    local rec = findRecord(sector)
    if not rec or type(rec.facs) ~= "table" or not rec.facs[fid] then return nil end
    return cloneEntry(fid, rec.facs[fid], rec)
end

function A.SectorRolesInfo(fac, knownOnly)
    local fid = normFac(fac)
    local out = { critical = {}, contested = {}, border = {}, core = {}, t = tonumber(A._sectorRoles and A._sectorRoles.t) or 0 }
    if fid == "" then return out end
    local maxT = 0
    for _, rec in pairs(A._sectorRoles and A._sectorRoles.bySec or {}) do
        if type(rec) == "table" and type(rec.facs) == "table" and rec.facs[fid] then
            if not knownOnly or rec.known == true then
                local e = cloneEntry(fid, rec.facs[fid], rec)
                local bucket = out[e.role]
                if bucket then
                    bucket[#bucket + 1] = e
                    if e.t > maxT then maxT = e.t end
                end
            end
        end
    end
    for _, role in ipairs(ROLES) do
        table.sort(out[role], function(a, b) return tostring(a.name) < tostring(b.name) end)
    end
    if maxT > 0 then out.t = maxT end
    return out
end

-- CONTRACT PROPOSED (Claude -> Gemini) item (1): read-only plain getters with fog of war inside the getter.
function A.SectorRole(fac, sectorName)
    local fid = normFac(fac)
    if fid == "" then return nil end
    local info = A.SectorRoleInfo(fid, sectorName)
    if not info then return nil end
    if fid ~= "player" and info.known ~= true then return nil end
    return info.role
end

function A.SectorRoles(fac)
    local st = A._sectorRoles or {}
    local avail = (next(st.bySec or {}) ~= nil) or (tonumber(st.t) or 0) > 0
    local fid = normFac(fac)
    local info = A.SectorRolesInfo(fid, fid ~= "player")
    local function namesOf(list)
        local names = {}
        for _, item in ipairs(list or {}) do
            names[#names + 1] = item.name
        end
        return names
    end
    return {
        available = avail and fid ~= "",
        at = math.max(tonumber(st.t) or 0, tonumber(info.t) or 0),
        critical = namesOf(info.critical),
        core = namesOf(info.core),
        border = namesOf(info.border),
        contested = namesOf(info.contested),
    }
end

local function roleNotes(r)
    local notes = {}
    if r.yard then notes[#notes + 1] = "shipyard" end
    if r.wharf then notes[#notes + 1] = "wharf" end
    if r.contested and r.role ~= "contested" then notes[#notes + 1] = "contested" end
    if r.border and r.role ~= "border" then notes[#notes + 1] = "border" end
    return notes
end

function A.SectorRolePromptLine(fac, sector)
    local fid = normFac(fac)
    local r = A.SectorRoleInfo(fid, sector)
    if not r then return nil end
    local own = (r.owner == fid) and "your " or ""
    local rtitle = ROLE_TITLE[r.role] or tostring(r.role)
    local notes = roleNotes(r)
    if r.role == "contested" and r.owner ~= "" and r.owner ~= fid then
        notes[#notes + 1] = "held by " .. r.owner
    end
    local tail = (#notes > 0) and (" (" .. table.concat(notes, ", ") .. ")") or ""
    return string.format("%s: %s%s sector%s", r.name, own, rtitle, tail)
end

local function formatBucket(items, withNotes, cap)
    if not items or #items == 0 then return nil end
    local shown, limit = {}, cap or 8
    for i = 1, math.min(#items, limit) do
        local r = items[i]
        if withNotes then
            local notes = roleNotes(r)
            shown[#shown + 1] = (#notes > 0) and (r.name .. " (" .. table.concat(notes, ", ") .. ")") or r.name
        else
            shown[#shown + 1] = r.name
        end
    end
    local extra = #items - #shown
    if extra > 0 then shown[#shown + 1] = "(+" .. extra .. " more)" end
    return table.concat(shown, ", ")
end

function A.SectorRoleCouncilBlock(fac)
    local fid = normFac(fac)
    if fid == "" then return nil end
    local roles = A.SectorRolesInfo(fid, false)
    if #roles.critical == 0 and #roles.contested == 0 and #roles.border == 0 and #roles.core == 0 then
        return nil
    end
    local lines = {}
    local crit = formatBucket(roles.critical, true, 8)
    if crit then lines[#lines + 1] = "- Critical (shipyard/wharf): " .. crit end
    local cont = formatBucket(roles.contested, false, 8)
    if cont then lines[#lines + 1] = "- Contested: " .. cont end
    local bord = formatBucket(roles.border, false, 8)
    if bord then lines[#lines + 1] = "- Border (1 jump from hostile space): " .. bord end
    local core = formatBucket(roles.core, false, 6)
    if core then lines[#lines + 1] = "- Core: " .. core end
    if #lines == 0 then return nil end
    return "\nSECTOR ROLES (engine facts, connected sectors):\n" .. table.concat(lines, "\n")
end

function A.SectorRoleGovernorBlock(sectorsStr)
    if type(sectorsStr) ~= "string" or sectorsStr == "" then return nil end
    if not next(A._sectorRoles and A._sectorRoles.bySec or {}) then return nil end
    local seen, lines = {}, {}
    for seg in sectorsStr:gmatch("[^,;]+") do
        local name = seg:gsub("^%s+", ""):gsub("%s+$", "")
        local k = normSec(name)
        if k ~= "" and not seen[k] then
            seen[k] = true
            local line = A.SectorRolePromptLine("player", name)
            if line then lines[#lines + 1] = "- " .. line end
        end
    end
    if #lines == 0 then return nil end
    return "\nSECTOR ROLES (engine facts for your governed sectors):\n" .. table.concat(lines, "\n")
end

function A.ResolveDoctrineSectorRole(fac, roleName, knownOnly)
    local raw = tostring(roleName or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("s$", "")
    if not ROLE_TITLE[raw] then return {} end
    local roles = A.SectorRolesInfo(fac or "player", knownOnly == true)
    local out = {}
    for _, e in ipairs(roles[raw] or {}) do
        out[#out + 1] = e.name
    end
    return out
end

function A.SectorRoleDoctrineLines(docList, fac)
    if type(docList) ~= "table" or #docList == 0 then return nil end
    if not next(A._sectorRoles and A._sectorRoles.bySec or {}) then return nil end
    local fid = normFac(fac ~= nil and fac ~= "" and fac or "player")
    local mentioned = {}
    for _, d in ipairs(docList) do
        local low = " " .. tostring(type(d) == "table" and d.t or d or ""):lower() .. " "
        for _, role in ipairs(ROLES) do
            if low:find("[^%a]" .. role .. "s?[^%a]") then
                mentioned[role] = true
            end
        end
    end
    local parts = {}
    for _, role in ipairs(ROLES) do
        if mentioned[role] then
            local names = A.ResolveDoctrineSectorRole(fid, role, fid ~= "player")
            if #names > 0 then
                parts[#parts + 1] = ROLE_TITLE[role] .. " = " .. table.concat(names, ", ")
            end
        end
    end
    if #parts == 0 then return nil end
    return "- Role-to-sector map (" .. fid .. "): " .. table.concat(parts, "; ")
end

function A.SectorRolePlansBlock(sectorName, planText, rosterText)
    if not next(A._sectorRoles and A._sectorRoles.bySec or {}) then return nil end
    local lines, seen = {}, {}
    local function addLine(key, txt)
        if not txt or seen[key] then return end
        seen[key] = true
        lines[#lines + 1] = txt
    end
    if type(sectorName) == "string" and sectorName ~= "" and sectorName ~= "unknown" then
        local pl = A.SectorRolePromptLine("player", sectorName)
        if pl then addLine("p:" .. normSec(sectorName), "- " .. pl) end
    end
    local hay = (" " .. tostring(planText or "") .. "\n" .. tostring(rosterText or "") .. " "):lower()
    if hay:find("%S") then
        local recs = {}
        for k, rec in pairs(A._sectorRoles.bySec or {}) do
            if type(rec) == "table" and rec.name and #rec.name >= 3 then
                recs[#recs + 1] = { k = k, rec = rec }
            end
        end
        table.sort(recs, function(a, b) return a.rec.name < b.rec.name end)
        for _, item in ipairs(recs) do
            local rec = item.rec
            local lname = rec.name:lower()
            if hay:find(lname, 1, true) then
                local pl = A.SectorRolePromptLine("player", rec.name)
                if pl then
                    addLine("p:" .. item.k, "- " .. pl)
                elseif rec.known == true then
                    local ownerFac = (rec.owner and rec.owner ~= "") and rec.owner or nil
                    if ownerFac and rec.facs and rec.facs[ownerFac] then
                        local fl = A.SectorRolePromptLine(ownerFac, rec.name)
                        if fl then addLine("e:" .. item.k, "- " .. fl .. " [" .. ownerFac .. "]") end
                    else
                        local fids = {}
                        for fid in pairs(rec.facs or {}) do
                            if fid ~= "player" then fids[#fids + 1] = fid end
                        end
                        table.sort(fids)
                        if fids[1] then
                            local fl = A.SectorRolePromptLine(fids[1], rec.name)
                            if fl then addLine("e:" .. item.k, "- " .. fl .. " [" .. fids[1] .. "]") end
                        end
                    end
                end
            end
        end
    end
    local docLine = A.SectorRoleDoctrineLines(A._docs and A._docs.player, "player")
    if docLine then addLine("doc:map", docLine) end
    if #lines == 0 then return nil end
    return "\nSECTOR ROLES (engine facts, fog of war enforced):\n" .. table.concat(lines, "\n")
end

local function rankFromTitleOrCorps(idx)
    if type(idx) ~= "number" then return nil end
    if type(A.CORPS_RANKS) == "table" and A.CORPS_RANKS[idx] and RANK_ORDER[A.CORPS_RANKS[idx]] then
        return RANK_ORDER[A.CORPS_RANKS[idx]]
    end
    if type(A.RANK_TITLES) == "table" and A.RANK_TITLES[idx] then
        local tl = tostring(A.RANK_TITLES[idx]):lower():gsub("^%s+", ""):gsub("%s+$", "")
        local tlu = tl:gsub("[%s%-]+", "_")
        if RANK_ORDER[tl] then return RANK_ORDER[tl] end
        if RANK_ORDER[tlu] then return RANK_ORDER[tlu] end
    end
    return idx + 1
end

local function rankLevel(rankKey)
    local strKey, rawN
    if type(rankKey) == "table" then
        strKey = rankKey.key or rankKey.abbr or rankKey.title
        rawN = tonumber(rankKey.n)
    else
        strKey = rankKey
        rawN = tonumber(rankKey)
    end
    local k = tostring(strKey or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local ku = k:gsub("[%s%-]+", "_")
    if RANK_ORDER[k] then return RANK_ORDER[k] end
    if RANK_ORDER[ku] then return RANK_ORDER[ku] end
    if k ~= "" then
        if type(A.RANK_TITLES) == "table" then
            for idx, title in ipairs(A.RANK_TITLES) do
                local tl = tostring(title or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
                local tlu = tl:gsub("[%s%-]+", "_")
                if tl == k or tlu == ku then
                    return rankFromTitleOrCorps(idx)
                end
            end
        end
        if type(A.RankN) == "function" then
            local rn = A.RankN(k) or A.RankN(ku)
            if tonumber(rn) then return rankFromTitleOrCorps(tonumber(rn)) end
        end
    end
    if rawN then
        return rankFromTitleOrCorps(rawN)
    end
    return 0
end

function A.SectorRoleCriticalAuthorityCheck(sectorName, remainingDefenders, officerRankKey)
    local r = A.SectorRoleInfo("player", sectorName)
    if not r or r.role ~= "critical" then return true, nil end
    if (tonumber(remainingDefenders) or 0) > 0 then return true, nil end
    if rankLevel(officerRankKey) >= RANK_ORDER.commodore then return true, nil end
    return false, "pulling the last defender out of Critical sector " .. r.name .. " requires Commodore or higher"
end

if RegisterEvent then
    RegisterEvent("AIChat.sector_roles_begin", function(_, p) A.SectorRolesOnBegin(p) end)
    RegisterEvent("AIChat.sector_roles_sec", function(_, p) A.SectorRolesOnSector(p) end)
    RegisterEvent("AIChat.sector_roles_done", function(_, p) A.SectorRolesOnDone(p) end)
    RegisterEvent("AIChat.sector_roles_flip", function(_, p) A.SectorRolesOnFlip(p) end)
end

log("aic_sector_roles.lua loaded")
