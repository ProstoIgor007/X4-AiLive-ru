-- aic_laws.lua - TRAFFIC-CONTROL-1 S1a (Ken 2026-11-28): declared contraband and wanted persons.
--
-- Nothing is contraband in your space until you declare it in conversation to someone with the authority to make law:
-- a seated governor (for their sector(s)), your Admiral or Chief of Police (for the realm or a player sector).
-- Said to anyone else (a trader, foreign officer, sub-Admiral pilot, civilian, unappointed manager, or by courier),
-- nothing is declared or repealed and the briefing says so plainly.
--
-- Wares match strictly against real X4 economy + inventory wares; persons match strictly against real records
-- (known factions' agents, corps deserters, named officers/contacts/smugglers on record) - never invented.
-- Read-only view: A.LawsView(realm) -> { available, laws }. Repeal goes through conversation only.
-- Every declared or repealed law files one routine INBOX record (SIMPLE-UI-1) via the existing comms_incoming path.
-- Its own file: aic_uix.lua is far past the editor limit. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LAWS] " .. tostring(m)) end end

local ffiOk, ffi = pcall(require, "ffi")
if ffiOk and ffi then
    pcall(ffi.cdef, [[
        uint32_t GetNumWares(const char* tags, bool research, const char* licenceownerid, const char* exclusiontags);
        uint32_t GetWares(const char** result, uint32_t resultlen, const char* tags, bool research, const char* licenceownerid, const char* exclusiontags);
    ]])
end

A.LAWS_V = 1
A.LAWS_MAX = 40
local TOKEN = "aic_laws"

A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.law = A.VOICE_FAMILY.law or { tier = "report", cat = "governors" }

local function emitUi(ctrl, payload, customEmit)
    if type(customEmit) == "function" then
        local ok, res = pcall(customEmit, "ai_influence", ctrl, payload)
        return ok and res ~= false
    end
    if type(A.EmitUi) == "function" then
        return A.EmitUi(ctrl, payload) == true
    end
    local add = rawget(_G, "AddUITriggeredEvent")
    if type(add) ~= "function" then return false end
    local c = tostring(ctrl or "")
    if c == "" then return false end
    local tp = type(payload)
    if tp == "table" then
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
        return add("aic_rgo", c) ~= false
    elseif tp == "string" then
        add("aic_rk", ""); add("aic_rs", payload); return add("aic_rgo", c) ~= false
    elseif tp == "number" then
        add("aic_rn", "", payload); return add("aic_rgo", c) ~= false
    elseif tp == "boolean" then
        add("aic_rb", "", payload); return add("aic_rgo", c) ~= false
    end
    return add("aic_rgo", c) ~= false
end

local function ensureState()
    if type(A._laws) ~= "table" then
        A._laws = { seq = 0, list = {}, ready = false, hydrating = false }
    end
    A._laws.seq = tonumber(A._laws.seq) or 0
    if type(A._laws.list) ~= "table" then A._laws.list = {} end
    return A._laws
end
ensureState()

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function squeeze(s)
    return trim(tostring(s or ""):gsub("[%c%s]+", " "))
end

local function normWords(s)
    return trim(tostring(s or ""):lower():gsub("[^%w%s%-']", " "):gsub("%s+", " "))
end

local function normCompact(s)
    return (tostring(s or ""):lower():gsub("[^%w]+", ""))
end

local function copyArray(arr)
    if type(arr) ~= "table" then return nil end
    local out = {}
    for i = 1, #arr do out[i] = arr[i] end
    return out
end

local function copyPerson(p)
    if type(p) ~= "table" then return nil end
    return {
        name = p.name and tostring(p.name) or nil,
        token = p.token and tostring(p.token) or nil,
        faction = p.faction and tostring(p.faction) or nil,
        category = p.category and tostring(p.category) or nil,
    }
end

local function copyLawPublic(l)
    if type(l) ~= "table" then return nil end
    return {
        id = l.id,
        kind = l.kind,
        what = l.what,
        wares = copyArray(l.wares),
        person = copyPerson(l.person),
        where = l.where,
        by = l.by,
        at = l.at,
        active = l.active ~= false,
    }
end

local function copyLawFull(l)
    local out = copyLawPublic(l)
    if not out then return nil end
    out.byToken = l.byToken
    out.repealedAt = l.repealedAt
    out.repealedBy = l.repealedBy
    return out
end

local function gameNow(opts)
    if type(opts) == "table" and tonumber(opts.now) then return tonumber(opts.now) end
    local ok, t = pcall(function() return A.GameSeconds and A.GameSeconds() end)
    if ok and tonumber(t) then return tonumber(t) end
    return 0
end

local function sectorEq(a, b)
    local na = normWords(tostring(a or "")):gsub("%s+sector$", "")
    local nb = normWords(tostring(b or "")):gsub("%s+sector$", "")
    return na ~= "" and na == nb
end

local WARE_CACHE = nil
function A.LawsResetForTest(ready)
    A._laws = { seq = 0, list = {}, ready = ready == true, hydrating = false }
    WARE_CACHE = nil
end

-- ---------------------------------------------------------------- store & #781 guarded persistence
local function trimToCap(list)
    while #list > A.LAWS_MAX do
        local dropped = false
        for i = 1, #list do
            if list[i] and list[i].active == false then
                table.remove(list, i)
                dropped = true
                break
            end
        end
        if not dropped then table.remove(list, 1) end
    end
end

local function lawFingerprint(l)
    if type(l) ~= "table" then return "" end
    local w = copyArray(l.wares) or {}
    table.sort(w)
    local p = type(l.person) == "table" and (tostring(l.person.category or "") .. ":" .. tostring(l.person.token or "") .. ":" .. tostring(l.person.faction or "") .. ":" .. normWords(l.person.name or "")) or ""
    return tostring(l.kind or "") .. "|" .. normWords(l.where or "") .. "|" .. table.concat(w, ",") .. "|" .. p
end

local function save()
    local S = ensureState()
    if not (A.StoreCard and A.NewCard) then return false end
    local c = A.NewCard()
    c.lv = A.LAWS_V
    c.seq = S.seq
    c.laws = {}
    for _, l in ipairs(S.list) do
        local row = copyLawFull(l)
        if row then c.laws[#c.laws + 1] = row end
    end
    return A.StoreCard(TOKEN, c)
end

-- pure: merge stored card into live store without losing either side (#781)
function A.LawsMerge(S, card)
    S = type(S) == "table" and S or ensureState()
    local mine = type(S.list) == "table" and S.list or {}
    local out, byId, byFp = {}, {}, {}
    local maxId = tonumber(S.seq) or 0
    local function accept(raw)
        if type(raw) ~= "table" then return end
        local row = copyLawFull(raw)
        if not row or (row.kind ~= "ware" and row.kind ~= "person") or tostring(row.what or "") == "" then return end
        local id = tonumber(row.id)
        if not id or id <= 0 then
            maxId = maxId + 1
            id = maxId
        elseif id > maxId then
            maxId = id
        end
        row.id = id
        local idx = byId[id]
        if idx then
            out[idx] = row
        else
            out[#out + 1] = row
            byId[id] = #out
            if row.active ~= false then byFp[lawFingerprint(row)] = #out end
        end
    end
    if type(card) == "table" and type(card.laws) == "table" then
        if tonumber(card.seq) and tonumber(card.seq) > maxId then maxId = tonumber(card.seq) end
        for _, row in ipairs(card.laws) do accept(row) end
    end
    for _, row in ipairs(mine) do
        local preHydrate = type(row) == "table" and row._preHydrate == true
        local id = tonumber(type(row) == "table" and row.id)
        local fp = lawFingerprint(row)
        if not preHydrate and id and byId[id] then
            -- Live mutation on the same hydrated id (e.g., repeal) wins over stale snapshot
            local cur = out[byId[id]]
            if cur and row.active == false and cur.active ~= false then
                out[byId[id]] = copyLawFull(row)
            end
        elseif fp ~= "" and byFp[fp] and type(row) == "table" and row.active ~= false then
            -- Same active rule already present from card
        else
            local fresh = copyLawFull(row)
            if fresh then
                maxId = maxId + 1
                fresh.id = maxId
                accept(fresh)
            end
        end
    end
    trimToCap(out)
    S.seq = maxId
    S.list = out
    S.ready = true
    return S
end

function A.LawsHydrate()
    local S = ensureState()
    if S.hydrating or not A.LoadCard then return end
    S.hydrating = true
    A.LoadCard(TOKEN, function(card)
        A.LawsMerge(S, card)
        log("laws restored: " .. #S.list .. " on record")
    end)
end

-- ---------------------------------------------------------------- closed real-ware catalog
local function buildWareIndex(entries)
    local idx = {
        items = {},
        byId = {},
        byLow = {},
        byCompact = {},
    }
    local seenId = {}
    for _, e in ipairs(entries or {}) do
        if type(e) == "table" and type(e.id) == "string" and e.id ~= "" then
            local nm = trim(e.name or "")
            if nm ~= "" and not seenId[e.id] then
                seenId[e.id] = true
                local low = normWords(nm)
                local cmp = normCompact(nm)
                local rec = { id = e.id, name = nm, low = low, compact = cmp, tag = e.tag or "economy" }
                idx.items[#idx.items + 1] = rec
                idx.byId[e.id] = rec
                idx.byLow[low] = rec
                if cmp ~= "" then
                    idx.byCompact[cmp] = idx.byCompact[cmp] or rec
                    local noS = cmp:gsub("s$", "")
                    if #noS >= 3 and idx.byCompact[noS] == nil then idx.byCompact[noS] = rec end
                    if idx.byCompact[cmp .. "s"] == nil then idx.byCompact[cmp .. "s"] = rec end
                end
            end
        end
    end
    table.sort(idx.items, function(a, b)
        if #a.low ~= #b.low then return #a.low > #b.low end
        return a.id < b.id
    end)
    return idx
end

function A.LawsWareCatalog(override)
    if type(override) == "table" then
        local entries = {}
        if #override > 0 then
            for _, e in ipairs(override) do entries[#entries + 1] = e end
        else
            for id, name in pairs(override) do entries[#entries + 1] = { id = id, name = name } end
        end
        return buildWareIndex(entries)
    end
    if WARE_CACHE then return WARE_CACHE end
    local entries = {}
    local seen = {}
    local gwd = rawget(_G, "GetWareData")
    if ffiOk and ffi and ffi.C and type(gwd) == "function" then
        for _, tag in ipairs({ "economy", "inventory" }) do
            pcall(function()
                local n = tonumber(ffi.C.GetNumWares(tag, false, nil, "")) or 0
                if n > 0 then
                    local buf = ffi.new("const char*[?]", n)
                    n = tonumber(ffi.C.GetWares(buf, n, tag, false, nil, "")) or 0
                    for i = 0, n - 1 do
                        if buf[i] ~= nil then
                            local id = ffi.string(buf[i])
                            if id ~= "" and not seen[id] then
                                local okW, wn = pcall(gwd, id, "name")
                                if okW and type(wn) == "string" and trim(wn) ~= "" then
                                    seen[id] = true
                                    entries[#entries + 1] = { id = id, name = trim(wn), tag = tag }
                                end
                            end
                        end
                    end
                end
            end)
        end
    end
    WARE_CACHE = buildWareIndex(entries)
    if #WARE_CACHE.items > 0 then log("ware catalog indexed: " .. #WARE_CACHE.items .. " real ware(s)") end
    return WARE_CACHE
end

local function lookupExactWare(phrase, cat)
    local w = normWords(phrase)
    if w == "" then return nil end
    if cat.byLow[w] then return cat.byLow[w] end
    local c = normCompact(phrase)
    if c ~= "" and cat.byCompact[c] then return cat.byCompact[c] end
    if cat.byId[phrase] then return cat.byId[phrase] end
    return nil
end

local function cleanCandidateWare(s)
    local p = normWords(s)
    local prev
    repeat
        prev = p
        p = trim(p
            :gsub("^anyone carrying%s+", "")
            :gsub("^any ship carrying%s+", "")
            :gsub("^anyone smuggling%s+", "")
            :gsub("^any cargo of%s+", "")
            :gsub("^cargo of%s+", "")
            :gsub("^shipments? of%s+", "")
            :gsub("^crates? of%s+", "")
            :gsub("^trade in%s+", "")
            :gsub("^possession of%s+", "")
            :gsub("^all%s+", "")
            :gsub("^any%s+", "")
            :gsub("^every%s+", "")
            :gsub("^the%s+", "")
            :gsub("^our%s+", "")
            :gsub("^such as%s+", ""))
    until p == prev
    p = trim(p
        :gsub("%s+as contraband$", "")
        :gsub("%s+as illegal$", "")
        :gsub("%s+from the banned list$", "")
        :gsub("%s+from the ban list$", "")
        :gsub("%s+from our ban list$", ""))
    return p
end

local function findBoundedWareIn(part, cat)
    -- Only match when the residual text outside the matched ware is empty or non-substantive;
    -- e.g. "containers of space fuel" matches Spacefuel, while "unobtanium" returns nil and "ice police" does not match.
    local best, bestS, bestE = nil, nil, nil
    for _, rec in ipairs(cat.items) do
        local patVariants = { rec.low }
        local spaced = rec.low:gsub("(%l)(%u)", "%1 %2")
        if spaced ~= rec.low then patVariants[#patVariants + 1] = spaced end
        if #rec.low >= 6 and not rec.low:find(" ", 1, true) then
            for k = 3, #rec.low - 3 do
                patVariants[#patVariants + 1] = rec.low:sub(1, k) .. " " .. rec.low:sub(k + 1)
            end
        end
        for _, v in ipairs(patVariants) do
            local esc = v:gsub("([^%w])", "%%%1")
            local s1, e1 = part:find("%f[%w]" .. esc .. "s?%f[%W]")
            if s1 and (not best or #v > (bestE - bestS)) then
                best, bestS, bestE = rec, s1, e1
                break
            end
        end
        if best then break end
    end
    if not best then return nil end
    local rem = squeeze((part:sub(1, bestS - 1) .. " " .. part:sub(bestE + 1)):gsub("%f[%w](goods?|wares?|cargo|crates?|units?|items?|containers?|stock|supplies|contraband|illegal)%f[%W]", ""))
    if rem ~= "" then return nil end
    return best
end

function A.LawsMatchWares(phrase, catalog)
    local cat = (type(catalog) == "table" and catalog.items and catalog.byCompact) and catalog or A.LawsWareCatalog(catalog)
    local clean = cleanCandidateWare(phrase)
    if clean == "" then return { wares = {}, names = {}, matched = {}, unmatched = {} } end
    local whole = lookupExactWare(clean, cat)
    if whole then
        return {
            wares = { whole.id },
            names = { whole.name },
            matched = { { id = whole.id, name = whole.name, raw = clean } },
            unmatched = {},
        }
    end
    local sep = clean:gsub(",%s+and%s+", "|"):gsub("%s+and%s+", "|"):gsub("%s+or%s+", "|"):gsub("[,;&]+", "|")
    local matched, ids, names, unmatched, seenId = {}, {}, {}, {}, {}
    for seg in (sep .. "|"):gmatch("([^|]*)|") do
        local item = cleanCandidateWare(seg)
        if item ~= "" then
            local rec = lookupExactWare(item, cat) or findBoundedWareIn(item, cat)
            if rec then
                if not seenId[rec.id] then
                    seenId[rec.id] = true
                    ids[#ids + 1] = rec.id
                    names[#names + 1] = rec.name
                end
                matched[#matched + 1] = { id = rec.id, name = rec.name, raw = item }
            else
                unmatched[#unmatched + 1] = item
            end
        end
    end
    return { wares = ids, names = names, matched = matched, unmatched = unmatched }
end

-- ---------------------------------------------------------------- closed real-person catalog
local STOP_FAC_WORDS = {
    ["the"] = true, ["of"] = true, ["and"] = true, ["for"] = true, ["in"] = true,
    ["company"] = true, ["federation"] = true, ["republic"] = true, ["protectorate"] = true,
    ["patriarchy"] = true, ["empire"] = true, ["alliance"] = true, ["league"] = true,
    ["guild"] = true, ["pact"] = true, ["syndicate"] = true, ["order"] = true,
    ["queendom"] = true, ["kingdom"] = true, ["ministry"] = true, ["finance"] = true,
    ["realm"] = true, ["godrealm"] = true, ["pontifex"] = true, ["families"] = true,
    ["free"] = true, ["fallen"] = true, ["pioneers"] = true, ["rakers"] = true,
}

function A.LawsPersonSources(override)
    if type(override) == "table" then return override end
    local facs, seenFac = {}, {}
    local function addFac(id, name)
        id = trim(id)
        if id == "" or id == "player" or id == "ownerless" then return end
        local nm = trim(name or "")
        if nm == "" and A.FactionName then
            local okN, fn = pcall(A.FactionName, id)
            if okN and type(fn) == "string" then nm = trim(fn) end
        end
        if nm == "" then nm = id end
        if not seenFac[id] then
            seenFac[id] = true
            facs[#facs + 1] = { id = id, name = nm }
        end
    end
    if A.GovernmentRealms then
        local okR, list = pcall(A.GovernmentRealms)
        if okR and type(list) == "table" then
            for _, f in ipairs(list) do if type(f) == "table" then addFac(f.id, f.name) end end
        end
    end
    if A.HubFactions then
        local okH, list = pcall(A.HubFactions)
        if okH and type(list) == "table" then
            for _, f in ipairs(list) do if type(f) == "table" then addFac(f.id, f.name) end end
        end
    end
    if type(A.LAW) == "table" and type(A.LAW.factions) == "table" then
        for _, f in ipairs(A.LAW.factions) do if type(f) == "table" then addFac(f.id, f.name or f.id) end end
    end
    if type(A._facNames) == "table" then
        for id, nm in pairs(A._facNames) do addFac(id, nm) end
    end
    local search = A.SearchSources and A.SearchSources() or {}
    return {
        factions = facs,
        officers = search.officers or A._corpsOfficersAll or A._corpsOfficers or {},
        seats = search.seats or (type(A._corps) == "table" and A._corps.seat) or {},
        mia = search.mia or {},
        losses = search.losses or {},
        people = type(A._people) == "table" and A._people.list or {},
        poi = type(A._ciPoi) == "table" and A._ciPoi or {},
        inspect = type(A._insp) == "table" and A._insp.hist or {},
        rivals = type(A._rivals) == "table" and (A._rivals.list or A._rivals) or {},
    }
end

local function matchKnownFactionPhrase(q, factions)
    q = normWords(q)
    if q == "" then return nil end
    local best, bestLen = nil, 0
    for _, f in ipairs(factions or {}) do
        if type(f) == "table" and type(f.id) == "string" and f.id ~= "" then
            local idLow = normWords(f.id)
            local nmLow = normWords(f.name or "")
            local cands = {}
            if idLow ~= "" and idLow ~= "player" then cands[#cands + 1] = idLow end
            if nmLow ~= "" then cands[#cands + 1] = nmLow end
            local words = {}
            for w in nmLow:gmatch("%w+") do words[#words + 1] = w end
            for i = 1, #words do
                local w = words[i]
                if #w >= 4 and not STOP_FAC_WORDS[w] then cands[#cands + 1] = w end
                if i < #words then cands[#cands + 1] = words[i] .. " " .. words[i + 1] end
            end
            for _, cand in ipairs(cands) do
                local esc = cand:gsub("([^%w])", "%%%1")
                if q == cand or q:find("%f[%w]" .. esc .. "%f[%W]") then
                    if #cand > bestLen then best, bestLen = f, #cand end
                end
            end
        end
    end
    return best
end

local function stripPersonPrefix(s)
    local p = normWords(s)
    local prev
    repeat
        prev = p
        p = trim(p
            :gsub("^anyone carrying%s+", "")
            :gsub("^any ship carrying%s+", "")
            :gsub("^any vessel carrying%s+", "")
            :gsub("^anyone harbouring%s+", "")
            :gsub("^anyone harboring%s+", "")
            :gsub("^anyone transporting%s+", "")
            :gsub("^anyone aiding%s+", "")
            :gsub("^anyone%s+", "")
            :gsub("^anybody%s+", "")
            :gsub("^all%s+", "")
            :gsub("^any%s+", "")
            :gsub("^the%s+", "")
            :gsub("^known smuggler%s+", "")
            :gsub("^known%s+", "")
            :gsub("^smuggler%s+", "")
            :gsub("^deserter%s+", "")
            :gsub("^captain%s+", "")
            :gsub("^commander%s+", "")
            :gsub("^admiral%s+", "")
            :gsub("^rear admiral%s+", "")
            :gsub("^commodore%s+", "")
            :gsub("^lieutenant commander%s+", "")
            :gsub("^lieutenant%s+", "")
            :gsub("^officer%s+", "")
            :gsub("^pilot%s+", "")
            :gsub("^person named%s+", "")
            :gsub("^agent%s+", "")
            :gsub("^spy%s+", ""))
    until p == prev
    return p
end

local function nameMatchesRecord(q, recName)
    local n = normWords(recName)
    if n == "" or #q < 3 then return false, 0 end
    if q == n then return true, 3 end
    local nBare = stripPersonPrefix(n)
    local qBare = stripPersonPrefix(q)
    if qBare ~= "" and nBare ~= "" and qBare == nBare then return true, 2 end
    if #qBare >= 4 then
        local esc = qBare:gsub("([^%w])", "%%%1")
        if n:find("%f[%w]" .. esc .. "%f[%W]") then return true, 1 end
    end
    return false, 0
end

function A.LawsMatchPerson(targetText, sources)
    local src = A.LawsPersonSources(sources)
    local raw = trim(targetText)
    local low = normWords(raw)
    if low == "" then return nil, "no_real_person" end

    -- 1. Corps deserters (real player military desertion category)
    if low:find("%f[%a]deserters?%f[%A]") or low:find("%f[%a]awol%f[%A]") then
        return { name = "corps deserters", category = "deserter", faction = "player" }
    end

    -- 2. Known faction agents / spies / operatives / envoys
    local hasAgentWord = low:find("%f[%a]agents?%f[%A]") or low:find("%f[%a]spies%f[%A]")
        or low:find("%f[%a]spy%f[%A]") or low:find("%f[%a]operatives?%f[%A]")
        or low:find("%f[%a]envoys?%f[%A]") or low:find("%f[%a]couriers?%f[%A]")
    if hasAgentWord then
        local stripped = stripPersonPrefix(raw)
        local qual = trim(stripped
            :gsub("%f[%a]agents?%f[%A]", " ")
            :gsub("%f[%a]spies%f[%A]", " ")
            :gsub("%f[%a]spy%f[%A]", " ")
            :gsub("%f[%a]operatives?%f[%A]", " ")
            :gsub("%f[%a]envoys?%f[%A]", " ")
            :gsub("%f[%a]couriers?%f[%A]", " ")
            :gsub("%f[%a]of%f[%A]", " ")
            :gsub("%f[%a]from%f[%A]", " ")
            :gsub("%f[%a]for%f[%A]", " ")
            :gsub("%s+", " "))
        local fac = matchKnownFactionPhrase(qual, src.factions)
        if not fac then return nil, "no_real_person" end
        local label = squeeze(raw:gsub("^%s*anyone%s+carrying%s+", ""):gsub("^%s*any%s+ship%s+carrying%s+", ""):gsub("^%s*the%s+", ""))
        if label == "" then label = tostring(fac.name) .. " agents" end
        return { name = label, faction = fac.id, category = "faction_agents" }
    end

    -- 3. Named real record across known sources (never invent a person)
    local cands = {}
    local seenKey = {}
    local function consider(name, token, fac)
        name = trim(name or "")
        if name == "" then return end
        local ok, score = nameMatchesRecord(low, name)
        if not ok then return end
        local k = normWords(name) .. "|" .. tostring(token or "")
        if not seenKey[k] then
            seenKey[k] = true
            cands[#cands + 1] = { name = name, token = token, faction = fac, score = score }
        end
    end
    for _, o in ipairs(src.officers or {}) do
        if type(o) == "table" then consider(o.name, o.token, "player") end
    end
    for _, occ in pairs(src.seats or {}) do
        if type(occ) == "table" then consider(occ.n, occ.t, "player") end
    end
    for _, m in ipairs(src.mia or {}) do
        if type(m) == "table" then consider(m.name, m.seed and ("npc" .. tostring(m.seed):gsub("%-", "m")) or nil, "player") end
    end
    for _, l in ipairs(src.losses or {}) do
        if type(l) == "table" then consider(l.name, l.seed and ("npc" .. tostring(l.seed):gsub("%-", "m")) or nil, "player") end
    end
    for _, p in ipairs(src.people or {}) do
        if type(p) == "table" then consider(p.name, p.token, p.fac) end
    end
    if type(src.poi) == "table" then
        for _, p in pairs(src.poi) do
            if type(p) == "table" then consider(p.name or p.n, p.token or p.t, p.owner or p.o) end
        end
    end
    for _, h in ipairs(src.inspect or {}) do
        if type(h) == "table" then consider(h.captain or h.who or h.officer, h.seed and ("npc" .. tostring(h.seed):gsub("%-", "m")) or h.token, h.fac) end
    end
    for _, r in ipairs(src.rivals or {}) do
        if type(r) == "table" then consider(r.name, r.token, r.fac) end
    end
    if #cands == 0 then return nil, "no_real_person" end
    table.sort(cands, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.name < b.name
    end)
    -- If only a bare surname/single token matched multiple distinct people ambiguously, refuse to guess.
    if cands[1].score == 1 and #cands > 1 and normWords(cands[1].name) ~= normWords(cands[2].name) then
        return nil, "ambiguous_person"
    end
    local pick = cands[1]
    return {
        name = pick.name,
        token = (pick.token and pick.token ~= "") and tostring(pick.token) or nil,
        faction = (pick.faction and pick.faction ~= "") and tostring(pick.faction) or nil,
        category = "named",
    }
end

-- ---------------------------------------------------------------- authority verification
local function govSectorsFor(ctx, token, govView)
    local list = {}
    local rawGov = trim(tostring(ctx.gov or ""):gsub("%s*::.*$", ""))
    if rawGov ~= "" then
        if A.GovSectorList then
            list = A.GovSectorList(rawGov)
        else
            for part in (rawGov .. " + "):gmatch("(.-)%s%+%s") do
                part = trim(part)
                if part ~= "" then list[#list + 1] = part end
            end
        end
    end
    if #list == 0 and type(govView) == "table" and govView.available and type(govView.sectors) == "table" then
        for _, sec in ipairs(govView.sectors) do
            if type(sec) == "table" and type(sec.governors) == "table" then
                for _, g in ipairs(sec.governors) do
                    if type(g) == "table" and ((token and g.token == token) or (ctx.target and g.name == ctx.target)) then
                        list[#list + 1] = sec.name
                    end
                end
            end
        end
    end
    return list
end

local function matchGovSector(whereReq, govSectors)
    if A.GovSectorMatch then return A.GovSectorMatch(whereReq, govSectors) end
    local q = normWords(whereReq):gsub("%s+sector$", "")
    for _, s in ipairs(govSectors or {}) do
        if normWords(s):gsub("%s+sector$", "") == q then return s end
    end
    return nil
end

local function playerOwnedSectors(govView)
    local out = {}
    if type(govView) ~= "table" or type(govView.available) ~= "table" or govView.available.sectors ~= true then
        return nil
    end
    for _, sec in ipairs(govView.sectors or {}) do
        if type(sec) == "table" and type(sec.name) == "string" and sec.name ~= "" then
            if sec.owner == "player" or sec.kind == "sector" or sec.kind == "holding" then
                out[#out + 1] = sec.name
            end
        end
    end
    return out
end

function A.LawsAuthority(ctx, card, token, whereReq, govView)
    if type(ctx) ~= "table" then
        return { ok = false, reason = "no_context", why = "No authority context is available." }
    end
    if ctx.courier then
        return { ok = false, reason = "courier", why = "Law cannot be declared or repealed by courier letter; speak in person or live comms." }
    end
    local owned = (tostring(ctx.npc_owned) == "1" or tostring(ctx.real_facid or "") == "player")
    if not owned then
        return { ok = false, reason = "foreign", why = "Foreign characters cannot declare or repeal law in your space." }
    end

    local who = trim(ctx.target or "")
    local tok = token or (A.ResolveNpcToken and A.ResolveNpcToken(ctx)) or ""

    -- Seated Governor (civil law over their own governed sector(s) only)
    if ctx.role == "manager" then
        local dismissedNow = type(ctx._gcNow) == "table" and ctx._gcNow.kind == "dismiss"
        if tostring(ctx.gov or "") == "" or dismissedNow then
            return { ok = false, reason = "not_governor", why = "An unappointed station manager cannot declare or repeal law. Appoint a governor or speak to your Admiral." }
        end
        local govSectors = govSectorsFor(ctx, tok, govView)
        if #govSectors == 0 then
            return { ok = false, reason = "no_governed_sectors", why = "No governed sectors are assigned to this governor." }
        end
        if whereReq == "realm" then
            return { ok = false, reason = "scope_exceeds_governor", why = "A governor can only declare or repeal law in their governed sector(s), not across all your space. Take realm-wide law to your Admiral." }
        end
        local scopes
        if whereReq and whereReq ~= "" then
            local matched = matchGovSector(whereReq, govSectors)
            if not matched then
                return { ok = false, reason = "outside_sector", why = "Governor " .. (who ~= "" and who or "here") .. " governs " .. table.concat(govSectors, ", ") .. ", not " .. tostring(whereReq) .. "." }
            end
            scopes = { matched }
        else
            scopes = govSectors
        end
        return {
            ok = true,
            role = "governor",
            scopes = scopes,
            govSectors = govSectors,
            label = "Governor " .. (who ~= "" and who or "Unknown"),
            token = tok,
        }
    end

    -- Civilian crew & non-commissioned pilots stay outside authority
    if (A.RankCivilianForContext and A.RankCivilianForContext(ctx))
        or (A.RankNcmForContext and A.RankNcmForContext(ctx))
        or (A.CorpsOutsideNavy and A.CorpsOutsideNavy(ctx)) then
        return { ok = false, reason = "civilian_or_ncm", why = "Civilian crew and non-commissioned pilots cannot declare or repeal law." }
    end

    -- Chief of Police / Admiral
    local isChief = (tostring(ctx.office or "") == "chief_of_police" or tostring(ctx.role or "") == "chief_of_police")
    local rankObj = A.RankOf and A.RankOf(card, ctx)
    local rankKey = (rankObj and rankObj.key) or (type(card) == "table" and card.rank) or nil
    if tok ~= "" and A.RankPostKey then
        local okPk, pk = pcall(A.RankPostKey, tok, rankKey)
        if okPk and type(pk) == "string" and pk ~= "" then rankKey = pk end
    end
    if rankKey == "civilian" or rankKey == "ncm" then
        return { ok = false, reason = "civilian_or_ncm", why = "Civilian crew and non-commissioned pilots cannot declare or repeal law." }
    end

    if isChief or rankKey == "admiral" then
        local scopes
        if not whereReq or whereReq == "" or whereReq == "realm" then
            scopes = { "realm" }
        else
            local gv = govView or (A.GovernmentLine and A.GovernmentLine("player"))
            local knownSectors = playerOwnedSectors(gv)
            if knownSectors then
                local matched = matchGovSector(whereReq, knownSectors)
                if not matched then
                    return { ok = false, reason = "outside_player_space", why = tostring(whereReq) .. " is not listed among your held sectors or holdings." }
                end
                scopes = { matched }
            else
                scopes = { trim(whereReq) }
            end
        end
        return {
            ok = true,
            role = isChief and "chief_of_police" or "admiral",
            scopes = scopes,
            label = (isChief and "Chief of Police " or "Admiral ") .. (who ~= "" and who or "Unknown"),
            token = tok,
        }
    end

    return { ok = false, reason = "rank_too_low", why = "Only a seated sector governor (for their sector) or your Admiral (for the realm) can declare or repeal law." }
end

-- ---------------------------------------------------------------- conversation intent parser
local function extractScope(s)
    local body = squeeze(s)
    local low = body:lower()
    -- Strip temporal / legal trailing modifiers before looking for "in <Sector>"
    local stripped = body
        :gsub(",?%s*[Ff]rom today%.?$", "")
        :gsub(",?%s*[Ff]rom now on%.?$", "")
        :gsub(",?%s*[Ee]ffective immediately%.?$", "")
        :gsub(",?%s*[Ii]mmediately%.?$", "")
        :gsub(",?%s*[Ss]tarting today%.?$", "")
        :gsub(",?%s*[Rr]ight now%.?$", "")
        :gsub(",?%s*[Uu]ntil further notice%.?$", "")
    stripped = trim(stripped:gsub("[%.!;:,]+$", ""))

    local realmPats = {
        "%s+across all of our space", "%s+across all our space", "%s+across all your space",
        "%s+across all my space", "%s+across the entire realm", "%s+across the realm",
        "%s+across our territory", "%s+across your territory",
        "%s+in all of our space", "%s+in all our space", "%s+in all your space",
        "%s+everywhere in our space", "%s+everywhere", "%s+realm%-wide", "%s+empire%-wide",
    }
    for _, pat in ipairs(realmPats) do
        local before = stripped:lower():match("^(.-)" .. pat .. "$")
        if before then
            return trim(stripped:sub(1, #before)), "realm"
        end
    end

    -- Check "in <Sector>" near end of clause (avoid splitting ware names, none of which use " in ")
    local pre, sec = stripped:match("^(.+)%s+[Ii]n%s+([A-Za-z0-9' %-]+)$")
    if pre and sec then
        sec = trim(sec)
        local secLow = sec:lower()
        if secLow ~= "my space" and secLow ~= "our space" and secLow ~= "your space" and secLow ~= "the realm"
            and secLow ~= "general" and secLow ~= "effect" and secLow ~= "conversation" then
            return trim(pre), sec
        else
            return trim(pre), "realm"
        end
    end
    return stripped, nil
end

local function isQuestionText(low)
    if low:find("what%s+is%s+banned") or low:find("what's%s+banned") or low:find("what%s+is%s+illegal")
        or low:find("what's%s+illegal") or low:find("what%s+is%s+contraband") or low:find("what's%s+contraband")
        or low:find("who%s+is%s+wanted") or low:find("who's%s+wanted") or low:find("what%s+laws")
        or low:find("list%s+.-laws") or low:find("show%s+.-laws") or low:find("what%s+are%s+our%s+laws") then
        return true
    end
    if low:find("^is%s+.+%s+banned") or low:find("^are%s+.+%s+banned")
        or low:find("^is%s+.+%s+illegal") or low:find("^are%s+.+%s+illegal")
        or low:find("^is%s+.+%s+contraband") or low:find("^are%s+.+%s+contraband")
        or low:find("^is%s+.+%s+wanted") or low:find("^are%s+.+%s+wanted") then
        return true
    end
    if low:find("%?%s*$") then
        if low:find("^what%f[%W]") or low:find("^which%f[%W]") or low:find("^who%f[%W]")
            or low:find("^is%f[%W]") or low:find("^are%f[%W]") or low:find("^do%f[%W]") or low:find("^have%f[%W]") then
            if low:find("banned") or low:find("illegal") or low:find("contraband") or low:find("wanted") or low:find("%f[%a]laws?%f[%A]") then
                return true
            end
        end
    end
    return false
end

local function isNonContrabandAsset(target)
    local l = normWords(target)
    return l == "ship" or l == "ships" or l == "the ship" or l == "their ship" or l == "their ships"
        or l == "station" or l == "the station" or l == "their station"
        or l == "sector" or l == "the sector" or l == "their fleet" or l == "fleet" or l == "command"
        or l == "your command" or l == "commission" or l == "your commission"
end

local DISCOURSE_MULTI = {
    "never mind that", "never mind", "forget that", "scratch that", "belay that", "ignore that",
    "on second thought", "second thought", "on that note", "by the way", "one more thing",
    "fair enough", "all right", "very well", "change of plan", "come to think of it",
    "in that case", "then again", "as for", "tell you what", "go ahead and",
    "i want you to", "i need you to", "i order you to", "i am ordering you to", "i'm ordering you to",
    "make sure", "see to it that", "from today", "effective immediately", "starting today", "right now",
}
local DISCOURSE_SINGLE = {
    "actually", "instead", "also", "okay", "ok", "alright", "fine", "understood",
    "right", "well", "now", "then", "so", "and", "but", "wait", "listen", "look",
    "hey", "please", "kindly", "immediately",
}
local VOCATIVE_HEADS = {
    "chief of police", "governor", "admiral", "chief", "captain", "sir", "ma'am",
}

local function stripLeadingDiscourse(s)
    local cur = squeeze(s)
    local prev
    repeat
        prev = cur
        local low = cur:lower()
        local stripped = false
        for _, phr in ipairs(DISCOURSE_MULTI) do
            if low:sub(1, #phr) == phr then
                local rest = cur:sub(#phr + 1)
                if rest == "" or rest:match("^[%s,.;:%-]+") then
                    cur = trim((rest:gsub("^[%s,.;:%-]+", "")))
                    stripped = true
                    break
                end
            end
        end
        if not stripped then
            low = cur:lower()
            for _, w in ipairs(DISCOURSE_SINGLE) do
                if low:sub(1, #w) == w then
                    local rest = cur:sub(#w + 1)
                    if rest ~= "" and rest:match("^[%s,.;:%-]+") then
                        cur = trim((rest:gsub("^[%s,.;:%-]+", "")))
                        stripped = true
                        break
                    end
                end
            end
        end
        if not stripped then
            low = cur:lower()
            for _, vh in ipairs(VOCATIVE_HEADS) do
                if low:sub(1, #vh) == vh then
                    local afterHead = cur:sub(#vh + 1)
                    local afterVoc = afterHead:match("^[,.;:]+%s+(.+)$")
                        or afterHead:match("^%s+%S+[,.;:]+%s+(.+)$")
                        or afterHead:match("^%s+%S+%s+%S+[,.;:]+%s+(.+)$")
                    if afterVoc and trim(afterVoc) ~= "" then
                        cur = trim(afterVoc)
                        stripped = true
                        break
                    end
                end
            end
        end
    until cur == prev or cur == ""
    return cur
end

local function parseSingleClause(clause)
    local raw = stripLeadingDiscourse(clause)
    if raw == "" then return nil end
    local low = raw:lower()

    if isQuestionText(low) then
        local _, whereReq = extractScope(raw:gsub("%?+$", ""))
        return { action = "query", where = whereReq }
    end

    -- 1. Repeal patterns FIRST so "lift the ban on space fuel" is never misread as declare
    local repealBody, repealWhere
    local cleanRaw = trim(raw:gsub("[%.!?;:]+$", ""))
    local repealPats = {
        "^[Ll]ift the ban on%s+(.+)$",
        "^[Ll]ift the prohibition on%s+(.+)$",
        "^[Ll]ift the warrant for%s+(.+)$",
        "^[Ll]ift the warrant on%s+(.+)$",
        "^[Rr]epeal the ban on%s+(.+)$",
        "^[Rr]epeal the law on%s+(.+)$",
        "^[Rr]epeal the law against%s+(.+)$",
        "^[Rr]epeal the warrant for%s+(.+)$",
        "^[Rr]epeal the warrant on%s+(.+)$",
        "^[Rr]epeal%s+(.+)$",
        "^[Rr]evoke the ban on%s+(.+)$",
        "^[Rr]evoke the law on%s+(.+)$",
        "^[Rr]evoke the law against%s+(.+)$",
        "^[Rr]evoke the warrant for%s+(.+)$",
        "^[Rr]evoke the warrant on%s+(.+)$",
        "^[Rr]escind the ban on%s+(.+)$",
        "^[Rr]escind the warrant for%s+(.+)$",
        "^[Rr]escind%s+(.+)$",
        "^[Ee]nd the ban on%s+(.+)$",
        "^[Cc]ancel the ban on%s+(.+)$",
        "^[Dd]rop the warrant for%s+(.+)$",
        "^[Dd]rop the warrant on%s+(.+)$",
        "^[Cc]lear the warrant for%s+(.+)$",
        "^[Cc]lear the warrant on%s+(.+)$",
        "^[Rr]emove%s+(.+)%s+from the ba[nm]n?e?d? list$",
        "^[Rr]emove%s+(.+)%s+from the wanted list$",
        "^[Rr]emove%s+(.+)%s+from the contraband list$",
        "^[Tt]ake%s+(.+)%s+off the ba[nm]n?e?d? list$",
        "^[Tt]ake%s+(.+)%s+off the wanted list$",
        "^[Tt]ake%s+(.+)%s+off the contraband list$",
        "^[Ll]egali[sz]e%s+(.+)$",
        "^[Dd]ecriminali[sz]e%s+(.+)$",
        "^[Uu]nban%s+(.+)$",
    }
    for _, pat in ipairs(repealPats) do
        local m = cleanRaw:match(pat)
        if m and trim(m) ~= "" then repealBody = trim(m); break end
    end
    if not repealBody then
        local repPreScope, repScopeTail = extractScope(cleanRaw)
        local scopedBody
        for _, pat in ipairs({
            "^[Rr]emove%s+(.+)%s+from the ba[nm]n?e?d? list$",
            "^[Rr]emove%s+(.+)%s+from the wanted list$",
            "^[Rr]emove%s+(.+)%s+from the contraband list$",
            "^[Tt]ake%s+(.+)%s+off the ba[nm]n?e?d? list$",
            "^[Tt]ake%s+(.+)%s+off the wanted list$",
            "^[Tt]ake%s+(.+)%s+off the contraband list$",
        }) do
            local m = repPreScope:match(pat)
            if m and trim(m) ~= "" then scopedBody = trim(m); break end
        end
        local subj = scopedBody
            or repPreScope:match("^(.+)%s+[Ii]s%s+[Nn]o%s+[Ll]onger%s+[Bb]anned$")
            or repPreScope:match("^(.+)%s+[Aa]re%s+[Nn]o%s+[Ll]onger%s+[Bb]anned$")
            or repPreScope:match("^(.+)%s+[Ii]s%s+[Nn]o%s+[Ll]onger%s+[Ii]llegal$")
            or repPreScope:match("^(.+)%s+[Aa]re%s+[Nn]o%s+[Ll]onger%s+[Ii]llegal$")
            or repPreScope:match("^(.+)%s+[Ii]s%s+[Nn]o%s+[Ll]onger%s+[Cc]ontraband$")
            or repPreScope:match("^(.+)%s+[Aa]re%s+[Nn]o%s+[Ll]onger%s+[Cc]ontraband$")
            or repPreScope:match("^(.+)%s+[Ii]s%s+[Nn]o%s+[Ll]onger%s+[Ww]anted$")
            or repPreScope:match("^(.+)%s+[Aa]re%s+[Nn]o%s+[Ll]onger%s+[Ww]anted$")
            or repPreScope:match("^[Aa]llow%s+(.+)%s+[Aa]gain$")
        if subj and trim(subj) ~= "" then
            repealBody = trim(subj)
            repealWhere = repScopeTail
        end
    end
    if repealBody then
        local tgt, whereReq = extractScope(repealBody)
        whereReq = whereReq or repealWhere
        if tgt == "" or isNonContrabandAsset(tgt) then return nil end
        return { action = "repeal", target = tgt, where = whereReq, what = tgt:lower() }
    end

    -- 2. Declare patterns (check leading imperative OR passive statement "<X> is banned/wanted in <Y>")
    local body, hintKind = nil, "auto"
    local prefixBody = stripLeadingDiscourse(cleanRaw)

    local bodyPreScope, scopeTail = extractScope(prefixBody)
    -- Passive / predicate declarations: "<what> is/are banned/illegal/contraband/wanted [in <sector>]"
    local subjPred = bodyPreScope:match("^(.+)%s+[Aa]re%s+[Nn]ow%s+[Bb]anned$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Nn]ow%s+[Bb]anned$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Bb]anned$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Bb]anned$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Nn]ow%s+[Ii]llegal$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Nn]ow%s+[Ii]llegal$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Ii]llegal$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Ii]llegal$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Nn]ow%s+[Cc]ontraband$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Nn]ow%s+[Cc]ontraband$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Cc]ontraband$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Cc]ontraband$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Oo]utlawed$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Oo]utlawed$")
        or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Pp]rohibited$")
        or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Pp]rohibited$")
    if subjPred and trim(subjPred) ~= "" then
        body, hintKind = trim(subjPred), "auto"
    end
    if not body then
        local wantedPred = bodyPreScope:match("^(.+)%s+[Aa]re%s+[Nn]ow%s+[Ww]anted$")
            or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Nn]ow%s+[Ww]anted$")
            or bodyPreScope:match("^(.+)%s+[Aa]re%s+[Ww]anted$")
            or bodyPreScope:match("^(.+)%s+[Ii]s%s+[Ww]anted$")
        if wantedPred and trim(wantedPred) ~= "" then
            body, hintKind = trim(wantedPred), "person"
        end
    end

    if not body then
        local pMatch = prefixBody:match("^[Dd]etain anyone carrying%s+(.+)$")
            or prefixBody:match("^[Dd]etain any ship carrying%s+(.+)$")
            or prefixBody:match("^[Aa]rrest anyone carrying%s+(.+)$")
            or prefixBody:match("^[Ss]top anyone carrying%s+(.+)$")
            or prefixBody:match("^[Ss]eize anyone carrying%s+(.+)$")
            or prefixBody:match("^[Dd]etain%s+(.+)$")
            or prefixBody:match("^[Aa]rrest%s+(.+)$")
            or prefixBody:match("^[Aa]pprehend%s+(.+)$")
            or prefixBody:match("^[Pp]ut a warrant out on%s+(.+)$")
            or prefixBody:match("^[Pp]ut a warrant out for%s+(.+)$")
            or prefixBody:match("^[Pp]ut a warrant on%s+(.+)$")
            or prefixBody:match("^[Pp]ut a warrant for%s+(.+)$")
            or prefixBody:match("^[Ii]ssue a warrant for%s+(.+)$")
            or prefixBody:match("^[Ii]ssue a warrant against%s+(.+)$")
            or prefixBody:match("^[Dd]eclare%s+(.+)%s+[Ww]anted$")
            or prefixBody:match("^[Mm]ark%s+(.+)%s+as%s+[Ww]anted$")
            or prefixBody:match("^[Mm]ark%s+(.+)%s+[Ww]anted$")
        if pMatch and trim(pMatch) ~= "" then
            local inner, innerScope = extractScope(pMatch)
            body, scopeTail, hintKind = inner, innerScope or scopeTail, "person"
        end
    end

    if not body then
        local wMatch = prefixBody:match("^[Bb]an all%s+(.+)$")
            or prefixBody:match("^[Bb]an%s+(.+)$")
            or prefixBody:match("^[Oo]utlaw%s+(.+)$")
            or prefixBody:match("^[Pp]rohibit%s+(.+)$")
            or prefixBody:match("^[Ff]orbid%s+(.+)$")
            or prefixBody:match("^[Dd]eclare%s+(.+)%s+as%s+[Cc]ontraband$")
            or prefixBody:match("^[Dd]eclare%s+(.+)%s+[Cc]ontraband$")
            or prefixBody:match("^[Dd]eclare%s+(.+)%s+as%s+[Ii]llegal$")
            or prefixBody:match("^[Dd]eclare%s+(.+)%s+[Ii]llegal$")
            or prefixBody:match("^[Dd]eclare%s+(.+)%s+[Bb]anned$")
            or prefixBody:match("^[Mm]ake%s+(.+)%s+[Ii]llegal$")
            or prefixBody:match("^[Mm]ake%s+(.+)%s+[Cc]ontraband$")
        if wMatch and trim(wMatch) ~= "" then
            local inner, innerScope = extractScope(wMatch)
            body, scopeTail, hintKind = inner, innerScope or scopeTail, "auto"
        end
    end

    -- "confiscate <ware>" only when NOT non-contraband ship/station assets
    if not body then
        local cMatch = prefixBody:match("^[Cc]onfiscate all%s+(.+)$") or prefixBody:match("^[Cc]onfiscate%s+(.+)$")
        if cMatch and trim(cMatch) ~= "" then
            local inner, innerScope = extractScope(cMatch)
            if not isNonContrabandAsset(inner) then
                body, scopeTail, hintKind = inner, innerScope or scopeTail, "ware"
            end
        end
    end

    if not body or trim(body) == "" then return nil end
    local cleanWhat = trim(body
        :gsub("%s+as contraband$", "")
        :gsub("%s+as illegal$", "")
        :gsub("%s+as banned$", "")
        :gsub("%s+as wanted$", "")
        :gsub("^[Tt]he%s+", "")
        :gsub("^[Aa]ll%s+", ""))
    if cleanWhat == "" or isNonContrabandAsset(cleanWhat) then return nil end
    return {
        action = "declare",
        hintKind = hintKind,
        target = cleanWhat,
        where = scopeTail,
        what = cleanWhat:lower(),
    }
end

function A.LawsParseIntent(text)
    local raw = squeeze(text)
    if raw == "" then return nil end

    local whole = parseSingleClause(raw)
    if whole then return whole end

    local clauses = {}
    local startIdx = 1
    for sepStart, sepEnd in raw:gmatch("()[%.!;]+%s+()") do
        local seg = trim(raw:sub(startIdx, sepStart - 1))
        if seg ~= "" then clauses[#clauses + 1] = seg end
        startIdx = sepEnd
    end
    local tailSeg = trim(raw:sub(startIdx))
    if tailSeg ~= "" then clauses[#clauses + 1] = tailSeg end

    if #clauses > 1 then
        for i = #clauses, 1, -1 do
            local parsed = parseSingleClause(clauses[i])
            if parsed and parsed.action ~= "query" then return parsed end
        end
        for i = #clauses, 1, -1 do
            local parsed = parseSingleClause(clauses[i])
            if parsed then return parsed end
        end
    end
    return nil
end

-- ---------------------------------------------------------------- active law queries & turn evaluation
local function formatScopePhrase(where)
    return (where == "realm" or where == nil or where == "") and "all your space" or tostring(where)
end

local function activeLawMatchesTarget(law, target, wareRes, personRes)
    if type(law) ~= "table" or law.active == false then return false end
    local tLow = normWords(target)
    if tLow == "everything" or tLow == "all laws" or tLow == "all contraband" then return true end
    local lawWhat = normWords(law.what or "")
    if tLow ~= "" and (lawWhat == tLow or lawWhat:find("%f[%w]" .. tLow:gsub("([^%w])", "%%%1") .. "%f[%W]")) then
        return true
    end
    if law.kind == "ware" and wareRes and #(wareRes.wares or {}) > 0 and type(law.wares) == "table" then
        local want = {}
        for _, wid in ipairs(wareRes.wares) do want[wid] = true end
        for _, wid in ipairs(law.wares) do if want[wid] then return true end end
    end
    if law.kind == "person" and personRes and type(law.person) == "table" then
        if law.person.category == "deserter" and personRes.category == "deserter" then return true end
        if law.person.faction and personRes.faction and law.person.faction == personRes.faction
            and law.person.category == "faction_agents" and personRes.category == "faction_agents" then
            return true
        end
        if law.person.token and personRes.token and law.person.token == personRes.token then return true end
        if law.person.name and personRes.name and normWords(law.person.name) == normWords(personRes.name) then return true end
    end
    return false
end

local function sameActiveLaw(a, b)
    return lawFingerprint(a) == lawFingerprint(b)
end

function A.LawsTurnInspect(ctx, card, text, token, opts)
    local S = ensureState()
    opts = type(opts) == "table" and opts or {}
    local intent = A.LawsParseIntent(text)
    if not intent then return nil end

    if intent.action == "query" then
        local act = {}
        for _, l in ipairs(S.list) do
            if type(l) == "table" and l.active ~= false then
                if not intent.where or intent.where == "realm" or l.where == "realm" or sectorEq(l.where, intent.where) then
                    act[#act + 1] = copyLawPublic(l)
                end
            end
        end
        return { action = "query", ok = true, active = act, where = intent.where }
    end

    local auth = A.LawsAuthority(ctx, card, token, intent.where, opts.govView)
    if not auth.ok then
        return { action = intent.action, ok = false, reason = auth.reason, why = auth.why, auth = auth }
    end

    if intent.action == "declare" then
        local low = normWords(intent.target)
        local personSignal = intent.hintKind == "person"
            or low:find("%f[%a]agents?%f[%A]") ~= nil
            or low:find("%f[%a]spies%f[%A]") ~= nil
            or low:find("%f[%a]spy%f[%A]") ~= nil
            or low:find("%f[%a]operatives?%f[%A]") ~= nil
            or low:find("%f[%a]envoys?%f[%A]") ~= nil
            or low:find("%f[%a]deserters?%f[%A]") ~= nil
            or low:find("%f[%a]awol%f[%A]") ~= nil

        local kind, wares, person
        if personSignal then
            local pr, pwhy = A.LawsMatchPerson(intent.target, opts.sources)
            if pr then
                kind, person = "person", pr
            elseif intent.hintKind == "person" then
                return { action = "declare", ok = false, reason = pwhy or "no_real_person",
                    why = "No known person, faction agent, or corps record matched \"" .. tostring(intent.target) .. "\"." }
            end
        end

        if not kind and intent.hintKind ~= "person" then
            local wr = A.LawsMatchWares(intent.target, opts.wares)
            if #(wr.unmatched or {}) > 0 then
                return { action = "declare", ok = false, reason = "unknown_ware", unknown = wr.unmatched,
                    why = "No such ware exists on the galaxy register: " .. table.concat(wr.unmatched, ", ") .. "." }
            end
            if #(wr.wares or {}) > 0 then
                kind, wares = "ware", wr.wares
            end
        end

        if not kind and intent.hintKind == "auto" and not personSignal then
            local pr = A.LawsMatchPerson(intent.target, opts.sources)
            if pr then kind, person = "person", pr end
        end

        if not kind then
            return {
                action = "declare",
                ok = false,
                reason = intent.hintKind == "person" and "no_real_person" or "no_real_ware",
                why = intent.hintKind == "person"
                    and ("No real person or known faction agents matched \"" .. tostring(intent.target) .. "\".")
                    or ("No real trade or inventory ware matched \"" .. tostring(intent.target) .. "\"."),
            }
        end

        local newScopes = {}
        for _, sc in ipairs(auth.scopes or {}) do
            local cand = { kind = kind, wares = wares, person = person, where = sc }
            local dup = false
            for _, ex in ipairs(S.list) do
                if type(ex) == "table" and ex.active ~= false and sameActiveLaw(ex, cand) then
                    dup = true
                    break
                end
            end
            if not dup then newScopes[#newScopes + 1] = sc end
        end
        if #newScopes == 0 then
            return { action = "declare", ok = false, reason = "already_active", why = "That is already law there.", auth = auth }
        end

        local whatText = (kind == "person" and person and person.name) or intent.what
        return {
            action = "declare",
            ok = true,
            kind = kind,
            what = whatText,
            wares = wares,
            person = person,
            scopes = newScopes,
            auth = auth,
        }
    end

    if intent.action == "repeal" then
        local wr = A.LawsMatchWares(intent.target, opts.wares)
        local pr = A.LawsMatchPerson(intent.target, opts.sources)
        local targets, matchedLaws, outsideHit = {}, {}, nil
        for _, l in ipairs(S.list) do
            if type(l) == "table" and l.active ~= false and activeLawMatchesTarget(l, intent.target, wr, pr) then
                if auth.role == "governor" then
                    if l.where == "realm" or not matchGovSector(l.where, auth.govSectors) then
                        outsideHit = l
                    elseif not intent.where or intent.where == "" or sectorEq(l.where, intent.where) then
                        targets[#targets + 1] = l.id
                        matchedLaws[#matchedLaws + 1] = copyLawPublic(l)
                    end
                else
                    if not intent.where or intent.where == "realm" or sectorEq(l.where, intent.where) then
                        targets[#targets + 1] = l.id
                        matchedLaws[#matchedLaws + 1] = copyLawPublic(l)
                    end
                end
            end
        end
        if #targets == 0 then
            if outsideHit then
                return {
                    action = "repeal",
                    ok = false,
                    reason = "scope_exceeds_governor",
                    why = "That law applies to " .. formatScopePhrase(outsideHit.where) .. ", outside Governor " .. trim(ctx and ctx.target or "") .. "'s jurisdiction.",
                    auth = auth,
                }
            end
            return { action = "repeal", ok = false, reason = "not_found", why = "No active law matched \"" .. tostring(intent.target) .. "\".", auth = auth }
        end
        return { action = "repeal", ok = true, targets = targets, matchedLaws = matchedLaws, auth = auth }
    end

    return nil
end

local function inspectionsEnforcing()
    return type(A.TRAFFIC) == "table" and tonumber(A.TRAFFIC.mode) ~= nil and tonumber(A.TRAFFIC.mode) > 0
end

local function standingLawsForAuthority(ctx, card, token, opts)
    local S = ensureState()
    opts = type(opts) == "table" and opts or {}
    local auth = A.LawsAuthority(ctx, card, token, nil, opts.govView)
    if type(auth) ~= "table" or not auth.ok then return nil, {} end
    local act = {}
    for _, l in ipairs(S.list) do
        if type(l) == "table" and l.active ~= false then
            if auth.role == "governor" then
                if l.where == "realm" or matchGovSector(l.where, auth.govSectors) then
                    act[#act + 1] = copyLawPublic(l)
                end
            else
                act[#act + 1] = copyLawPublic(l)
            end
        end
    end
    return auth, act
end

local function formatStandingLine(laws)
    if #(laws or {}) == 0 then
        return "THE STANDING LAW IN YOUR JURISDICTION: Nothing is currently declared contraband or wanted."
    end
    local parts = {}
    for _, l in ipairs(laws) do
        parts[#parts + 1] = (l.kind == "person" and "WANTED " or "BANNED ")
            .. tostring(l.what) .. " (" .. formatScopePhrase(l.where) .. ", by " .. tostring(l.by) .. ")"
    end
    return "THE STANDING LAW IN YOUR JURISDICTION: " .. table.concat(parts, "; ") .. "."
end

local function talksAboutLawChange(text)
    local s = normWords(text)
    if s == "" then return false end
    if s:find("contraband", 1, true) or s:find("outlaw", 1, true) or s:find("prohibit", 1, true)
        or s:find("unban", 1, true) or s:find("legaliz", 1, true) or s:find("legalis", 1, true)
        or s:find("decriminal", 1, true) or s:find("repeal", 1, true) or s:find("rescind", 1, true)
        or s:find("ban list", 1, true) or s:find("banned list", 1, true) or s:find("wanted list", 1, true) then
        return true
    end
    if s:find("%f[%a]bans?%f[%A]") or s:find("%f[%a]banned%f[%A]") or s:find("%f[%a]banning%f[%A]") then
        return true
    end
    local hasLawVerb = s:find("%f[%a]lift%f[%A]") or s:find("%f[%a]revoke%f[%A]")
        or s:find("%f[%a]end%f[%A]") or s:find("%f[%a]cancel%f[%A]")
        or s:find("%f[%a]drop%f[%A]") or s:find("%f[%a]clear%f[%A]")
        or s:find("%f[%a]remove%f[%A]") or s:find("%f[%a]declare%f[%A]")
        or s:find("%f[%a]enact%f[%A]") or s:find("%f[%a]pass%f[%A]")
    local hasLawNoun = s:find("%f[%a]laws?%f[%A]") or s:find("%f[%a]warrants?%f[%A]")
    return hasLawVerb ~= nil and hasLawNoun ~= nil
end

-- Must always start with "\n\nTHE " when non-empty to satisfy gov.block prompt signature ("^\n\n[TY][HO][EU]").
function A.LawsPromptBlock(ctx, card, text, token, opts)
    local plan = A.LawsTurnInspect(ctx, card, text, token, opts)
    if type(ctx) == "table" then ctx._lawPlan = plan end
    local standAuth, standLaws = standingLawsForAuthority(ctx, card, token, opts)
    local standingLine = standAuth and formatStandingLine(standLaws) or nil

    if not plan then
        if talksAboutLawChange(text) then
            return "\n\n" .. (standingLine or "THE STANDING LAW:")
                .. " No law was declared or lifted this turn - you cannot enact law by saying so. Tell the player plainly without claiming anything changed."
        end
        if standAuth and #standLaws > 0 then
            return "\n\n" .. standingLine
        end
        return ""
    end

    if plan.action == "query" then
        if #(plan.active or {}) == 0 then
            return "\n\nTHE LAW IN YOUR SPACE: Nothing is currently declared contraband or wanted."
        end
        local parts = {}
        for _, l in ipairs(plan.active) do
            parts[#parts + 1] = (l.kind == "person" and "WANTED " or "BANNED ") .. tostring(l.what) .. " (" .. formatScopePhrase(l.where) .. ", by " .. tostring(l.by) .. ")"
        end
        return "\n\nTHE LAW IN YOUR SPACE: " .. table.concat(parts, "; ") .. "."
    end

    if plan.ok then
        if plan.action == "declare" then
            local whereNames = {}
            for _, sc in ipairs(plan.scopes or {}) do whereNames[#whereNames + 1] = formatScopePhrase(sc) end
            local enforceNote = inspectionsEnforcing()
                and " It is recorded; patrolling ships check traffic against it while inspections are turned on. Confirm it plainly in character without inventing items or powers."
                or " It is recorded; nobody is stopped for it unless inspections are turned on. Confirm only that the law is recorded - do NOT claim patrols, security, or station operations are stopping, searching, or refusing ships for it."
            return "\n\nTHE PLAYER IS DECLARING LAW right now: " .. tostring(plan.what)
                .. (plan.kind == "person" and " (wanted)" or " (banned contraband)")
                .. " in " .. table.concat(whereNames, " and ")
                .. ". This is within your authority as " .. tostring(plan.auth and plan.auth.label)
                .. " and takes effect on the register now." .. enforceNote
        elseif plan.action == "repeal" then
            local items = {}
            for _, l in ipairs(plan.matchedLaws or {}) do
                items[#items + 1] = tostring(l.what) .. " in " .. formatScopePhrase(l.where)
            end
            return "\n\nTHE PLAYER IS REPEALING LAW right now: " .. table.concat(items, "; ")
                .. ". This is within your authority as " .. tostring(plan.auth and plan.auth.label)
                .. " and takes effect now. Confirm the repeal plainly in character."
        end
    end

    return "\n\nTHE PLAYER SPOKE ABOUT MAKING OR REPEALING LAW, BUT NOTHING WAS CHANGED ("
        .. tostring(plan.why or "not authorised")
        .. "). No law was declared or lifted this turn - you cannot enact law by saying so. Do NOT claim any ban, contraband rule, warrant, or repeal was enacted or lifted."
        .. (standingLine and (" " .. standingLine) or "")
        .. " Tell the player plainly."
end

-- Split authority label ("Governor X", "Admiral X", "Chief of Police X") into role + bare name for A.Voice.
local function splitSpeaker(actorLabel)
    local lbl = trim(actorLabel or "")
    local rest = lbl:match("^Chief of Police%s+(.+)$")
    if rest and trim(rest) ~= "" then return "Chief of Police", trim(rest) end
    rest = lbl:match("^Governor%s+(.+)$")
    if rest and trim(rest) ~= "" then return "Governor", trim(rest) end
    rest = lbl:match("^Admiral%s+(.+)$")
    if rest and trim(rest) ~= "" then return "Admiral", trim(rest) end
    return "Authority", (lbl ~= "" and lbl or "Command")
end

-- SIMPLE-UI-1: one routine INBOX record per declared or repealed law.
-- Title MUST NOT contain "GOVERNOR" so aic_inbox.lua A.InboxCategory keeps it in RECORDS rather than NEEDS YOU.
local function emitInboxReport(action, law, actorLabel)
    local wherePhrase = formatScopePhrase(law.where)
    local isRealm = (law.where == "realm")
    local title, verbPhrase
    if action == "declare" then
        title = isRealm and "Law declared across your space" or ("Law declared in " .. tostring(law.where))
        verbPhrase = (law.kind == "person") and " wanted" or " is banned"
    else
        title = isRealm and "Law repealed across your space" or ("Law repealed in " .. tostring(law.where))
        verbPhrase = (law.kind == "person") and " is no longer wanted" or " is no longer banned"
    end
    local sender = tostring(actorLabel or law.by or "Command")
    local body = "Law " .. (action == "declare" and "declared" or "repealed")
        .. (isRealm and " across " or " in ") .. wherePhrase
        .. ": " .. tostring(law.what) .. verbPhrase .. " - " .. sender
    if type(A.Voice) == "function" then
        local spRole, spName = splitSpeaker(sender)
        A.Voice({
            family = "law",
            speaker = { token = law.byToken, name = spName, role = spRole, faction = "Player" },
            facts = { body },
            brief = "Report this " .. (action == "declare" and "newly declared law" or "repealed law")
                .. " briefly in character to your commander, using only the facts. Do not put the word Governor in the subject.",
            plain = { title = title, body = body, sender = sender },
            record = body,
            sender = sender,
            priority = "normal",
            key = "law|" .. tostring(action) .. "|" .. tostring(law.id),
        })
        return
    end
    emitUi("comms_incoming", {
        title = title,
        body = body,
        sender = sender,
        priority = "normal",
    })
end

function A.LawsCommitTurn(ctx, card, text, token, reply, opts)
    local S = ensureState()
    local plan = (type(ctx) == "table" and ctx._lawPlan) or A.LawsTurnInspect(ctx, card, text, token, opts)
    if type(ctx) == "table" then ctx._lawPlan = nil end
    if type(plan) ~= "table" or not plan.ok or plan.action == "query" then return nil end

    local t = gameNow(opts)
    local changed = {}
    if plan.action == "declare" then
        for _, sc in ipairs(plan.scopes or {}) do
            S.seq = (tonumber(S.seq) or 0) + 1
            local entry = {
                id = S.seq,
                kind = plan.kind,
                what = plan.what,
                wares = copyArray(plan.wares),
                person = copyPerson(plan.person),
                where = sc,
                by = plan.auth and plan.auth.label or "Command",
                byToken = plan.auth and plan.auth.token or nil,
                at = t,
                active = true,
                _preHydrate = (S.ready ~= true) or nil,
            }
            S.list[#S.list + 1] = entry
            trimToCap(S.list)
            changed[#changed + 1] = copyLawPublic(entry)
            emitInboxReport("declare", entry, entry.by)
            log("AIC LAWS declared #" .. tostring(entry.id) .. " kind=" .. tostring(entry.kind)
                .. " what=" .. tostring(entry.what) .. " where=" .. tostring(entry.where) .. " by=" .. tostring(entry.by))
        end
        save()
        return changed
    elseif plan.action == "repeal" then
        local want = {}
        for _, id in ipairs(plan.targets or {}) do want[id] = true end
        local actor = plan.auth and plan.auth.label or "Command"
        for _, l in ipairs(S.list) do
            if type(l) == "table" and want[l.id] and l.active ~= false then
                l.active = false
                l.repealedAt = t
                l.repealedBy = actor
                changed[#changed + 1] = copyLawPublic(l)
                emitInboxReport("repeal", l, actor)
                log("AIC LAWS repealed #" .. tostring(l.id) .. " what=" .. tostring(l.what)
                    .. " where=" .. tostring(l.where) .. " by=" .. tostring(actor))
            end
        end
        if #changed > 0 then save() end
        return #changed > 0 and changed or nil
    end
    return nil
end

-- ---------------------------------------------------------------- read-only getters (CONTRACT PROPOSED)
-- NOTE: A.LawRepeal is intentionally NOT exposed: repeal goes through conversation only.
function A.LawsView(realm)
    local S = ensureState()
    if realm ~= nil and realm ~= "player" then
        return { available = false, laws = {} }
    end
    if S.ready ~= true then
        return { available = false, laws = {} }
    end
    local out = {}
    for _, l in ipairs(S.list) do
        local row = copyLawPublic(l)
        if row then out[#out + 1] = row end
    end
    return { available = true, laws = out }
end

function A.LawsActiveForSector(sectorName)
    local S = ensureState()
    if S.ready ~= true then return {} end
    local out = {}
    for _, l in ipairs(S.list) do
        if type(l) == "table" and l.active ~= false then
            if l.where == "realm" or (sectorName and sectorEq(l.where, sectorName)) then
                out[#out + 1] = copyLawPublic(l)
            end
        end
    end
    return out
end

if A.GuardStore then
    A.GuardStore(TOKEN, save, A.LawsHydrate)
else
    pcall(A.LawsHydrate)
end

log("aic_laws.lua loaded")
