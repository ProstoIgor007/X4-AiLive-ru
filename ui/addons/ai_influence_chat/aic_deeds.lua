-- aic_deeds.lua - CLAUDE COMPANION-1 #263 SPEC-BOND-DEEDS-1 slice 1: shared deeds build closeness, the player's misdeeds cost it.
--
-- Ken's 12-18 audit (a player wants a wingman who remembers a hard fight and grows closer by flying together) and his ruling the
-- same day ("it probably doesn't feel good to lose friends so why is bond decay even a thing"): bond no longer fades with time
-- (#260), so deeds are how it moves. #708 closed the conversation farm with "words propose, deeds earn"; until now no deed earned.
--
-- Deeds here are real engine events only, each counted once by its id:
--   fight     an own ship's combat record (MD Vet_note -> AIChat.vet_mark: a kill, a kill under its command, a loss in its wing)
--             while the Commander's own ship is within DEEDS.near of it, or it IS the Commander's ship. One engagement = the
--             record's battle number (a new one after 20 min of quiet), so a long fight counts once.
--   promoted  the Commander granted them a higher rank (aic_rank.lua, a marked hook); a reduction costs bond.
--   threat    the Commander threatened or insulted them (aic_temper.lua, a marked hook) - the misdeed; fear and resentment are
--             applied there as before.
-- Each deed also goes into their memory, so they can bring it up later. Gains are capped per service day (DEC-111: one hour of
-- play) so one great battle cannot max a bond; misdeeds always count.
-- SETTINGS SOCIAL > CONVERSATION "Shared deeds build bonds" (s_bondDeeds): OFF = no deed moves a bond and none is remembered here.
-- Not yet (slice 2, recorded on #263): a shipmate lost under the Commander's orders; a promise to them kept or broken (no record of
-- the Commander's promises exists yet).

local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][DEEDS] " .. tostring(m)) end end
local function s(v) return v == nil and "" or tostring(v) end

A.DEEDS = A.DEEDS or { on = true }
A.DEEDS.near = 15000            -- metres: "beside the Commander"
A.DEEDS.cap = 8                 -- most bond deeds may add in one service day
A.DEEDS.keep = 40               -- deed ids remembered per person (replays add nothing)
A.DEEDS.size = { fight = 3, promoted = 4, reduced = -3, threatened = -2, insulted = -1 }

local function gameDay()
    if A.GameDay then local ok, d = pcall(A.GameDay); if ok and tonumber(d) then return tonumber(d) end end
    return 0
end

-- ---------------------------------------------------------------- pure
-- applies one deed to a card -> the raw bond change applied (0 = replay, capped or off), why
-- deed = { id = "fight:AXK-824:7", kind = "fight", fact = "..." (optional), delta = n (optional, else DEEDS.size[kind]) }
function A.DeedApply(card, deed, now, faction)
    if type(card) ~= "table" or type(deed) ~= "table" or s(deed.id) == "" then return 0, "no deed" end
    if A.DEEDS.on == false then return 0, "off" end
    card.deeds = type(card.deeds) == "table" and card.deeds or {}
    for _, id in ipairs(card.deeds) do if id == deed.id then return 0, "replay" end end
    card.deeds[#card.deeds + 1] = deed.id
    while #card.deeds > A.DEEDS.keep do table.remove(card.deeds, 1) end
    local want = tonumber(deed.delta) or tonumber(A.DEEDS.size[s(deed.kind)]) or 0
    local day = math.floor(tonumber(now) or 0)
    if card.deedDay ~= day then card.deedDay, card.deedGot = day, 0 end
    local got = want
    if want > 0 then
        got = math.max(0, math.min(want, A.DEEDS.cap - (tonumber(card.deedGot) or 0)))
        card.deedGot = (tonumber(card.deedGot) or 0) + got
    end
    if got ~= 0 and A.AddBond then A.AddBond(card, got, faction) end
    if s(deed.fact) ~= "" and A.AddCardFact then A.AddCardFact(card, deed.fact, "game_observed", 14, "deed") end
    return got, (got < want and want > 0) and "capped" or "applied"
end

-- pure: the MD wire "k=v|k=v" -> table
function A.DeedParse(param)
    local p = {}
    for pair in s(param):gmatch("([^|]+)") do
        local k, v = pair:match("^([^=]+)=(.*)$")
        if k then p[k] = v end
    end
    return p
end

-- pure: a vet_mark -> the fight deed's id (one per ship per engagement), or nil
function A.DeedFightId(p)
    if type(p) ~= "table" or s(p.id) == "" or s(p.seed) == "" then return nil end
    local battles = s(p.vet):match("^%-?%d+:%-?%d+:(%d+)")
    if not battles then return nil end
    return "fight:" .. p.id .. ":" .. battles
end

-- pure: the memory line for a fight
function A.DeedFightFact(sector, ship, aboard)
    local where = s(sector) ~= "" and (" in " .. sector) or ""
    if aboard then return "fought a battle" .. where .. " with the Commander aboard my ship" end
    return "fought beside the Commander" .. where .. (s(ship) ~= "" and (" flying the " .. ship) or "")
end

-- ---------------------------------------------------------------- live reads (engine)
local ffi, C
pcall(function()
    ffi = require("ffi")
    C = ffi.C
    pcall(ffi.cdef, "typedef uint64_t UniverseID;")
    pcall(ffi.cdef, "UniverseID GetPlayerOccupiedShipID(void);")
    pcall(ffi.cdef, "UniverseID GetPlayerContainerID(void);")
    pcall(ffi.cdef, "UniverseID GetContextByClass(UniverseID componentid, const char* classname, bool includeself);")
    pcall(ffi.cdef, "float GetDistanceBetween(UniverseID component1id, UniverseID component2id);")
    pcall(ffi.cdef, "bool IsComponentClass(UniverseID componentid, const char* classname);")
    pcall(ffi.cdef, "uint32_t GetNumAllFactionShips(const char* factionid);")
    pcall(ffi.cdef, "uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
end)

-- idcode -> component, rebuilt at most once a minute (a kill fires this; a big fleet must not walk every hull each time)
local codes, codesAt = {}, -1e9
local function shipByCode(idc)
    if not (C and GetComponentData and GetCurRealTime) or s(idc) == "" then return nil end
    local now = GetCurRealTime()
    if codes[idc] == nil and now - codesAt > 60 then
        codesAt = now
        codes = {}
        pcall(function()
            local n = C.GetNumAllFactionShips("player")
            if n == 0 then return end
            local buf = ffi.new("UniverseID[?]", n)
            n = C.GetAllFactionShips(buf, n, "player")
            for i = 0, n - 1 do
                local sid = ConvertStringTo64Bit(tostring(buf[i]))
                local c = s(GetComponentData(sid, "idcode"))
                if c ~= "" then codes[c] = sid end
            end
        end)
    end
    return codes[idc]
end

-- live: is this own ship beside the Commander right now? -> near, sector name, the Commander aboard it
function A.DeedBeside(idc)
    local sid = shipByCode(idc)
    if not sid then return false end
    local ok, near, sec, aboard = pcall(function()
        local me = C.GetPlayerOccupiedShipID()
        if me == 0 then
            me = C.GetPlayerContainerID()
            if me == 0 or not C.IsComponentClass(me, "ship") then return false end
        end
        local secId = C.GetContextByClass(sid, "sector", false)
        local secName = secId ~= 0 and s(GetComponentData(ConvertStringTo64Bit(tostring(secId)), "name")) or ""
        -- 1178 live: an engine id prints "134774855ULL" and the stored one "134774855" - compare them converted, never as text
        if ConvertStringTo64Bit(tostring(me)) == sid then return true, secName, true end
        if C.GetContextByClass(me, "sector", false) ~= secId then return false end
        return C.GetDistanceBetween(me, sid) <= A.DEEDS.near, secName, false
    end)
    if not ok then return false end
    return near == true, sec, aboard == true
end

-- ---------------------------------------------------------------- events
local checked = {}   -- fight id -> real time of the last "not beside" read (one engagement is re-read at most every 20 s)
local function onVetMark(_, param)
    if A.DEEDS.on == false or not A.WithCard then return end
    local p = A.DeedParse(param)
    local id = A.DeedFightId(p)
    if not id then return end
    local now = GetCurRealTime and GetCurRealTime() or 0
    if checked[id] == true or (checked[id] and now - checked[id] < 20) then return end
    local near, sec, aboard = A.DeedBeside(p.id)
    if not near then checked[id] = now; return end
    checked[id] = true
    local tok = "npc" .. s(p.seed):gsub("%-", "m")
    local fact = A.DeedFightFact(sec, p.name, aboard)
    pcall(A.WithCard, tok, function(card)
        local got, why = A.DeedApply(card, { id = id, kind = "fight", fact = fact }, gameDay())
        if why ~= "replay" and why ~= "off" and A.RomanceDeed then pcall(A.RomanceDeed, tok, card, p.who) end   -- SPEC-ROMANCE-1 #274 (1211)
        log("DEED " .. id .. " " .. s(p.who) .. ": " .. why .. " bond " .. (got >= 0 and "+" or "") .. got .. " -> " .. s(card.bond)
            .. " | " .. fact)
    end)
end

-- hooks for the marked blocks in aic_rank.lua and aic_temper.lua (the card is already in hand there; the caller stores it)
function A.DeedPromoted(card, fromN, toN, rankKey)
    fromN, toN = tonumber(fromN) or 0, tonumber(toN) or 0
    if fromN == toN then return 0 end
    local kind = toN > fromN and "promoted" or "reduced"
    local got, why = A.DeedApply(card, { id = kind .. ":" .. s(rankKey) .. ":" .. math.floor(gameDay()), kind = kind }, gameDay())
    log("DEED " .. kind .. " to " .. s(rankKey) .. ": " .. why .. " bond " .. got .. " -> " .. s(card and card.bond))
    return got
end
function A.DeedMisdeed(card, felt, stamp)
    if felt ~= "threatened" and felt ~= "insulted" then return 0 end
    local got, why = A.DeedApply(card, { id = felt .. ":" .. s(stamp or (GetCurRealTime and GetCurRealTime())), kind = felt }, gameDay())
    log("DEED " .. felt .. ": " .. why .. " bond " .. got .. " -> " .. s(card and card.bond))
    return got
end

-- ---------------------------------------------------------------- in conversation
-- 1179 live: Patricia Takahashi's card held "fought beside the Commander in Argon Prime flying the Eidolon" (weight 14) but sharp
-- recall chose 6 of her 16 memories and left it out twice, and asked about "that scrap with the Xenon raiders" she invented a
-- salvage run. What you went through together is said once in the briefing (char.deeds, so she can bring it up herself), and
-- rides on the Commander's line when the line asks about a fight (the #569d method).
A.DEEDS.show = 3                -- deed memories in the briefing
A.DEEDS.asks = { "fight", "fought", "battle", "combat", "engagement", "skirmish", "scrap", "dogfight", "attack", "raid",
    "xenon", "kha'ak", "khaak", "pirate", "together", "beside me", "with me out there", "under fire", "close call", "that was close" }
-- pure: the newest deed memories on a card -> { { t, d }, ... } newest first
function A.DeedFacts(card, n)
    local out = {}
    for _, f in ipairs(type(card) == "table" and type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" and f.c == "deed" and s(f.t) ~= "" then out[#out + 1] = { t = f.t, d = tonumber(f.d) or 0 } end
    end
    table.sort(out, function(a, b) return a.d > b.d end)
    while #out > (tonumber(n) or A.DEEDS.show) do table.remove(out) end
    return out
end
-- pure: "fought beside ... (earlier today)" - a service day is one hour of play (DEC-111)
local function ago(d, now)
    local h = math.floor((tonumber(now) or 0) - (tonumber(d) or 0))
    if h <= 0 then return "just now" elseif h == 1 then return "a day ago" end
    return h .. " days ago"
end
function A.DeedsLine(list, now)
    if type(list) ~= "table" or #list == 0 then return nil end
    local parts = {}
    for _, f in ipairs(list) do parts[#parts + 1] = f.t .. " (" .. ago(f.d, now) .. ")" end
    return table.concat(parts, "; ")
end
A.DEEDS.tail = " These are your own memories of real events. You may bring them up, joke about them or draw on them; never add a"
    .. " loss, a kill, damage or salvage they do not hold."
-- 1180 live: with the memory on the line she still repeated her own earlier "we retrieved only the floating debris" (three of
-- her lines in the history said so). Replay of that request: 3/3 salvage as sent, 0/3 with this sentence (probe1180d).
A.DEEDS.lineTail = " Any earlier line of yours that added salvage, debris or cargo to a fight is not in the record and was wrong: if it"
    .. " comes up, correct yourself."
-- the provider (char.deeds, section B, after char.shipmates)
function A.DeedsPromptFor(T)
    if A.DEEDS.on == false or type(T) ~= "table" then return nil end
    local ctx = T.ctx
    if type(ctx) ~= "table" or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil end
    local line = A.DeedsLine(A.DeedFacts(T.card), gameDay())
    if not line then return nil end
    return " WHAT YOU HAVE BEEN THROUGH WITH THE COMMANDER: " .. line .. "." .. A.DEEDS.tail
end
-- pure: does the Commander's line ask about a fight?
function A.DeedAsked(text)
    local low = " " .. s(text):lower() .. " "
    for _, w in ipairs(A.DEEDS.asks) do if low:find(w, 1, true) then return true end end
    return false
end
-- on the Commander's line (aic_providers.lua receipts, a marked hook)
function A.DeedFactsFor(ctx, text, card)
    if A.DEEDS.on == false or type(ctx) ~= "table" or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil end
    if not A.DeedAsked(text) then return nil end
    local line = A.DeedsLine(A.DeedFacts(card), gameDay())
    if not line then return nil end
    return "WHAT YOU WENT THROUGH WITH THE COMMANDER (your own memory, the engine's record): " .. line .. "." .. A.DEEDS.tail
        .. A.DEEDS.lineTail
end

if RegisterEvent then RegisterEvent("AIChat.vet_mark", onVetMark) end
log("aic_deeds.lua loaded")
