-- aic_shipmates.lua - COMPANION-1 SPEC-SHIPMATES-1 (#261, Ken's 12-18 audit; a player: crew "in basic social chat ... are
-- really unaware of each other and who they are"). The people aboard one ship, and the wing it flies in, know one another.
--
-- Read live from the engine at the start of a conversation turn (vanilla menu_map.lua crew info: GetPeople2 -> GetRoleTiers ->
-- GetRoleTierNPCs -> GetPersonName; the captain is "assignedaipilot"; the wing is GetCommander / GetSubordinates). Real names
-- only, never invented, and nothing is stored: a read is cached for one minute per ship so a conversation reads it once.
-- The text rides the existing "Officer ties" step (A.CorpsTiesPromptFor, SETTINGS SOCIAL "Officer ties" governs both).
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][SHIPMATES] " .. tostring(m)) end end

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("typedef uint64_t NPCSeed;")
cdef("typedef struct { const char* id; const char* name; const char* desc; uint32_t amount; uint32_t numtiers; bool canhire; } PeopleInfo;")
cdef("typedef struct { const char* name; int32_t skilllevel; uint32_t amount; } RoleTierData;")
cdef("uint32_t GetNumAllRoles(void);")
cdef("uint32_t GetPeople2(PeopleInfo* result, uint32_t resultlen, UniverseID controllableid, bool includearriving);")
cdef("uint32_t GetRoleTiers(RoleTierData* result, uint32_t resultlen, UniverseID controllableid, const char* role);")
cdef("uint32_t GetRoleTierNPCs(NPCSeed* result, uint32_t resultlen, UniverseID controllableid, const char* role, int32_t skilllevel);")
cdef("const char* GetPersonName(NPCSeed person, UniverseID controllableid);")
cdef("uint32_t GetNumAllFactionShips(const char* factionid);")
cdef("uint32_t GetAllFactionShips(UniverseID* result, uint32_t resultlen, const char* factionid);")
cdef("UniverseID GetPlayerOccupiedShipID(void);")
cdef("UniverseID GetPlayerContainerID(void);")
cdef("bool IsComponentClass(UniverseID componentid, const char* classname);")

local function s(x) return tostring(x == nil and "" or x) end
A.SHIPMATES = A.SHIPMATES or { crew = 6, wing = 4, ttl = 60, cache = {}, read = 80 }

-- ---------------------------------------------------------------- SPEC-SHIPMATES-2 (#273): they know each other as people
-- A player: the people aboard "don't even know about each other's existence ... in basic social chat they are really unaware of
-- each other and who they are". Since #261 they know names and posts. Now each person has THEIR people aboard (the commander's
-- companions first, then those of their own post), knows who the commander holds close, and how they get on with each - a
-- stable tie drawn from the two names, the same from both sides, so two shipmates asked about each other agree.
-- SETTING SOCIAL > CONVERSATION "Crew get on - or don't" (s_crewTies -> A.SHIPMATES.ties). OFF: names and posts only.
-- Nothing here moves an order, a skill, pay or a roll: it is how they speak of each other.
if A.SHIPMATES.ties == nil then A.SHIPMATES.ties = true end
-- pure: a number 0..n-1 from two names, the same whichever way round they are given
function A.ShipmatesPair(a, b, n)
    a, b = s(a):lower(), s(b):lower()
    if a > b then a, b = b, a end
    local h = 7
    for ch in (a .. "|" .. b):gmatch(".") do h = (h * 31 + ch:byte()) % 1000003 end
    return h % (n or 100)
end
A.SHIPMATES.TIES = {    -- out of 100; the rest are shipmates and no more
    { upto = 14, t = "a good friend of yours aboard" },
    { upto = 40, t = "you get on well" },
    { upto = 55, t = "you work well together" },
    { upto = 66, t = "you rub each other the wrong way" },
    { upto = 74, t = "you keep a polite distance" },
}
-- what the whole ship knows of someone the commander named (aic_companion.lua role ids)
A.SHIPMATES.COMP = { wingman = "the Commander's wingman", right_hand = "the Commander's right hand", friend = "a friend of the Commander",
    family = "family to the Commander", rival = "an old rival of the Commander", spouse = "married to the Commander" }
-- Ken 2026-12-19: only a marriage is known to the crew - courting, being together and a betrothal stay between the two of them
function A.ShipmatesTie(a, b)
    if A.SHIPMATES.ties == false or s(a) == "" or s(b) == "" then return nil end
    local x = A.ShipmatesPair(a, b, 100)
    for _, T in ipairs(A.SHIPMATES.TIES) do if x < T.upto then return T.t end end
    return nil
end
-- pure: the speaker's own people among the crew - companions, friends, their own post, then the rest; each list their own
function A.ShipmatesMine(crew, me, isMe, max)
    local mine, post = {}, nil
    for _, p in ipairs(crew) do if s(p.n) ~= "" and isMe(p.n) then post = s(p.r):lower() end end
    for i, p in ipairs(crew) do
        if s(p.n) ~= "" and not isMe(p.n) then
            local tie = A.ShipmatesTie(me, p.n)
            local rank = 3
            if A.SHIPMATES.ties ~= false then
                if p.comp and A.SHIPMATES.COMP[p.comp] then rank = 0
                elseif tie == A.SHIPMATES.TIES[1].t then rank = 1
                elseif post and s(p.r):lower() == post then rank = 2 end
            end
            mine[#mine + 1] = { p = p, tie = tie, rank = rank, at = (A.SHIPMATES.ties ~= false and me ~= "") and A.ShipmatesPair(me, p.n, 100000) or i }
        end
    end
    table.sort(mine, function(x, y)
        if x.rank ~= y.rank then return x.rank < y.rank end
        if x.at ~= y.at then return x.at < y.at end
        return s(x.p.n) < s(y.p.n)
    end)
    -- live 1198 (Katlin Hang, asked who gets on her nerves, named a good friend: all six by name were friends). The named come
    -- first, then two good friends, then one they do not get on with, then their own post and the rest.
    local out, used = {}, {}
    local function take(pred, cap)
        local n = 0
        for _, m in ipairs(mine) do
            if #out >= max or n >= cap then return end
            if not used[m] and pred(m) then out[#out + 1] = m; used[m] = true; n = n + 1 end
        end
    end
    take(function(m) return m.rank == 0 end, max)
    take(function(m) return m.rank == 1 end, 2)
    take(function(m) return m.tie == A.SHIPMATES.TIES[4].t end, 1)
    take(function(m) return m.rank ~= 1 end, max)
    take(function() return true end, max)
    return out, #mine
end
-- pure: what the whole crew knows of the commander's heart, as its own sentence | ""
-- live 1198 (Ty Gisler, asked who the commander is married to, invented a wife although the spouse was marked in the list above)
function A.ShipmatesHeart(list, me)
    if A.SHIPMATES.ties == false then return "" end
    local wed = nil
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" and s(e.n) ~= "" and s(e.n) ~= s(me) and e.r == "spouse" then wed = s(e.n) end
    end
    return wed and (" The Commander is married to " .. wed .. ": the whole crew knows it.")
        or " As far as the crew knows, the Commander is not married."
end

-- ---------------------------------------------------------------- pure: the line
-- r = { ship = name, captain = name|nil, crew = { { n = name, r = role } }, cmdr = { cap, ship }|nil, peers = { { cap, ship } },
--       subs = { { cap, ship } }, player = bool }; me = the speaker's own name (left out of every list)
function A.ShipmatesLine(r, me)
    if type(r) ~= "table" then return nil end
    me = s(me)
    local function isMe(n) return me ~= "" and (n == me or me:find(n, 1, true) ~= nil or n:find(me, 1, true) ~= nil) end
    local aboard = {}
    if r.player then aboard[#aboard + 1] = "the Commander" end
    if s(r.captain) ~= "" and not isMe(r.captain) then aboard[#aboard + 1] = (r.station and "Manager " or "Captain ") .. r.captain end
    if s(r.trader) ~= "" and not isMe(r.trader) then aboard[#aboard + 1] = r.trader .. " (ship trader)" end
    local mine, others = A.ShipmatesMine(type(r.crew) == "table" and r.crew or {}, me, isMe, A.SHIPMATES.crew or 6)
    for _, m in ipairs(mine) do
        local bits = {}
        if s(m.p.r) ~= "" then bits[#bits + 1] = m.p.r:lower() end
        if A.SHIPMATES.ties ~= false and m.p.comp and A.SHIPMATES.COMP[m.p.comp] then bits[#bits + 1] = A.SHIPMATES.COMP[m.p.comp] end
        local inner = table.concat(bits, ", ")
        if m.tie then inner = inner .. ((inner ~= "") and "; " or "") .. m.tie end
        aboard[#aboard + 1] = m.p.n .. ((inner ~= "") and (" (" .. inner .. ")") or "")
    end
    local total = others + math.max(0, (tonumber(r.count) or 0) - #(type(r.crew) == "table" and r.crew or {}))   -- everyone aboard but the speaker
    if total > #mine and #mine > 0 then aboard[#aboard + 1] = "and " .. (total - #mine) .. " more crew you know by sight" end
    -- 1174 live: "who commands your wing" under one "flying in your wing" heading read as no wing at all ("I am flying solo");
    -- each relation now says plainly who leads whom
    local W, used = A.SHIPMATES.wing or 4, 0
    local function who(w)
        if type(w) ~= "table" or used >= W then return nil end
        if (s(w.cap) == "" and s(w.ship) == "") or isMe(s(w.cap)) then return nil end
        used = used + 1
        return (s(w.cap) ~= "" and w.cap or "the crew") .. (s(w.ship) ~= "" and (" of the " .. w.ship) or "")
    end
    local parts = {}
    if #aboard > 0 then
        parts[#parts + 1] = (r.station and "on " or "aboard the ") .. (s(r.ship) ~= "" and r.ship or (r.station and "the station" or "ship"))
            .. " with you: " .. table.concat(aboard, ", ")
    end
    -- a ship that works for one of the commander's stations knows who runs it
    if type(r.home) == "table" and s(r.home.ship) ~= "" then
        parts[#parts + 1] = "your ship works for " .. r.home.ship
            .. ((s(r.home.cap) ~= "" and not isMe(r.home.cap)) and (", run by Manager " .. r.home.cap .. ": your orders come from there") or "")
    end
    if r.station then
        local own = {}
        for _, w in ipairs(type(r.subs) == "table" and r.subs or {}) do
            if #own < 6 and (s(w.cap) ~= "" or s(w.ship) ~= "") then
                own[#own + 1] = (s(w.cap) ~= "" and w.cap or "the crew") .. (s(w.ship) ~= "" and (" of the " .. w.ship) or "")
            end
        end
        if #own > 0 then parts[#parts + 1] = "ships that work for this station, their captains known to you: " .. table.concat(own, "; ") end
        if #parts == 0 then return nil end
        return table.concat(parts, ". ")
    end
    local lead = who(r.cmdr)
    if lead then parts[#parts + 1] = "your ship flies in a wing led by " .. lead .. ": you take your orders from that lead" end
    local function list(t)
        local out = {}
        for _, w in ipairs(type(t) == "table" and t or {}) do local x = who(w); if x then out[#out + 1] = x end end
        return out
    end
    local subs, peers = list(r.subs), list(r.peers)
    if #subs > 0 then parts[#parts + 1] = "you lead a wing - flying under your command: " .. table.concat(subs, "; ") end
    if #peers > 0 then parts[#parts + 1] = "your wingmates under the same lead: " .. table.concat(peers, "; ") end
    if #parts == 0 then return nil end
    return table.concat(parts, ". ")
end
-- the wording around it (one place; the gate pins it)
A.SHIPMATES.tail = " You know them as people you live and work beside: their names, their posts, and how you get on where it says"
    .. " so. The small stories behind that are yours to tell, in character - never a shared history the record does not hold."
    .. " They are part of your day: in personal talk you may bring one of them up by name. Someone who is not here and not in"
    .. " your record is a stranger to you: say so."

-- ---------------------------------------------------------------- live reads (engine)
local function shipByCode(idc)
    if not (C and GetComponentData) or s(idc) == "" then return nil end
    local ok, hit = pcall(function()
        local n = C.GetNumAllFactionShips("player")
        if n == 0 then return nil end
        local buf = ffi.new("UniverseID[?]", n)
        n = C.GetAllFactionShips(buf, n, "player")
        for i = 0, n - 1 do
            local sid = ConvertStringTo64Bit(tostring(buf[i]))
            if s(GetComponentData(sid, "idcode")) == idc then return sid end
        end
        return nil
    end)
    return ok and hit or nil
end
local function captainOf(sid)
    local nm = ""
    pcall(function()
        local p = GetComponentData(sid, "assignedaipilot")
        if p and p ~= 0 then nm = s(GetComponentData(ConvertStringTo64Bit(tostring(p)), "name")) end
    end)
    return nm
end
local function wingEntry(sid)
    if not sid or sid == 0 then return nil end
    local ok, name = pcall(GetComponentData, sid, "name")
    return { cap = captainOf(sid), ship = ok and s(name) or "" }
end
local function crewOf(sid, max)
    local out = {}
    pcall(function()
        local nr = tonumber(C.GetNumAllRoles()) or 0
        if nr == 0 then return end
        local roles = ffi.new("PeopleInfo[?]", nr)
        nr = tonumber(C.GetPeople2(roles, nr, sid, false)) or 0
        for i = 0, nr - 1 do
            local rid, rname, nt = ffi.string(roles[i].id), ffi.string(roles[i].name), tonumber(roles[i].numtiers) or 0
            if rid ~= "unassigned" and nt > 0 then
                local tiers = ffi.new("RoleTierData[?]", nt)
                nt = tonumber(C.GetRoleTiers(tiers, nt, sid, rid)) or 0
                for j = 0, nt - 1 do
                    local np = tonumber(tiers[j].amount) or 0
                    if np > 0 then
                        local seeds = ffi.new("NPCSeed[?]", np)
                        np = tonumber(C.GetRoleTierNPCs(seeds, np, sid, rid, tiers[j].skilllevel)) or 0
                        for k = 0, np - 1 do
                            if #out >= max then return end
                            local nm = ffi.string(C.GetPersonName(seeds[k], sid))
                            if nm ~= "" then
                                -- who the commander named among them (aic_past.lua token, aic_companion.lua record)
                                local tok = A.YoursTok and A.YoursTok(tostring(ffi.cast("int64_t", seeds[k]))) or nil
                                local e = tok and A.CompanionGet and A.CompanionGet(tok) or nil
                                out[#out + 1] = { n = nm, r = rname, tok = tok, comp = type(e) == "table" and e.r or nil }
                            end
                        end
                    end
                end
            end
        end
    end)
    return out
end
-- vanilla: a station's manager is "tradenpc", its ship trader "shiptrader" (entities; 0 when the post is empty)
local function postName(id, post)
    local nm = ""
    pcall(function()
        local p = GetComponentData(id, post)
        if p and p ~= 0 then nm = s(GetComponentData(ConvertStringTo64Bit(tostring(p)), "name")) end
    end)
    return nm
end
local function managerOf(id) return postName(id, "tradenpc") end
-- live: the commander's station this person runs or trades ships for -> its record (cached a minute per station)
function A.ShipmatesReadStation(name)
    name = s(name)
    if name == "" or type(GetContainedStationsByOwner) ~= "function" then return nil end
    local now = (type(GetCurTime) == "function" and GetCurTime()) or os.clock()
    local hit = A.SHIPMATES.cache["ST:" .. name]
    if hit and (now - hit.t) < (A.SHIPMATES.ttl or 60) then return hit.r end
    local r
    pcall(function()
        for _, st in ipairs(GetContainedStationsByOwner("player", nil, true) or {}) do
            local id = ConvertIDTo64Bit(st)
            local m, t = managerOf(id), postName(id, "shiptrader")
            if m == name or t == name then
                r = { station = true, ship = s(GetComponentData(id, "name")), captain = m, trader = t, crew = {}, peers = {}, subs = {} }
                for _, p in ipairs(GetSubordinates(st) or {}) do
                    if #r.subs >= 6 then break end
                    r.subs[#r.subs + 1] = wingEntry(ConvertIDTo64Bit(p))
                end
                break
            end
        end
    end)
    A.SHIPMATES.cache["ST:" .. name] = { t = now, r = r or false }
    if r then log("read station " .. r.ship .. ": manager " .. (r.captain ~= "" and "yes" or "none") .. ", ships " .. #r.subs) end
    return r
end
-- live: whoever is speaking -> their ship's record, or their station's when they have no ship
function A.ShipmatesFor(ctx)
    if type(ctx) ~= "table" then return nil end
    if s(ctx.npc_shipid) ~= "" then
        local ok, r = pcall(A.ShipmatesRead, ctx.npc_shipid)
        return ok and r or nil
    end
    local ok, r = pcall(A.ShipmatesReadStation, ctx.target)
    return ok and r or nil
end
-- live: the speaker's ship by id code -> the record ShipmatesLine reads (cached a minute per ship)
function A.ShipmatesRead(idc)
    idc = s(idc):upper()
    if idc == "" or not C then return nil end
    local now = (type(GetCurTime) == "function" and GetCurTime()) or os.clock()
    local hit = A.SHIPMATES.cache[idc]
    if hit and (now - hit.t) < (A.SHIPMATES.ttl or 60) then return hit.r end
    local sid = shipByCode(idc)
    if not sid then return nil end
    local r = { ship = s(GetComponentData(sid, "name")), captain = captainOf(sid), crew = crewOf(sid, A.SHIPMATES.read or 80),
                peers = {}, subs = {} }
    r.count = #r.crew
    -- 1174 live: the Commander aboard but not at the helm has no occupied ship (0) - the ship he stands in counts too
    -- 1178 live: an engine id prints "134774855ULL" and the stored one "134774855" - compare them converted, never as text
    pcall(function()
        local function id64(x) return ConvertStringTo64Bit(tostring(x)) end
        r.player = (id64(C.GetPlayerOccupiedShipID()) == sid) or (id64(C.GetPlayerContainerID()) == sid)
    end)
    -- vanilla menu_map.lua: GetCommander / GetSubordinates take and give Lua ids (ConvertIDTo64Bit for the 64-bit form)
    local lua = ConvertStringToLuaID and ConvertStringToLuaID(tostring(sid))
    local W = A.SHIPMATES.wing or 4
    pcall(function()
        local cmd = lua and GetCommander(lua)
        if cmd and GetComponentData(cmd, "isplayerowned") and C.IsComponentClass(ConvertIDTo64Bit(cmd), "station") then
            r.home = { cap = managerOf(ConvertIDTo64Bit(cmd)), ship = s(GetComponentData(cmd, "name")) }
        end
        if cmd and GetComponentData(cmd, "isplayerowned") and C.IsComponentClass(ConvertIDTo64Bit(cmd), "ship") then
            r.cmdr = wingEntry(ConvertIDTo64Bit(cmd))
            for _, p in ipairs(GetSubordinates(cmd) or {}) do
                local pid = ConvertIDTo64Bit(p)
                if tostring(pid) ~= tostring(sid) and #r.peers < W then r.peers[#r.peers + 1] = wingEntry(pid) end
            end
        end
    end)
    pcall(function()
        for _, p in ipairs((lua and GetSubordinates(lua)) or {}) do
            if #r.subs >= W then break end
            r.subs[#r.subs + 1] = wingEntry(ConvertIDTo64Bit(p))
        end
    end)
    A.SHIPMATES.cache[idc] = { t = now, r = r }
    log("read " .. idc .. ": captain " .. (r.captain ~= "" and "yes" or "none") .. ", crew " .. #r.crew .. ", wing "
        .. ((r.cmdr and 1 or 0) + #r.peers + #r.subs))
    return r
end

-- ---------------------------------------------------------------- the prompt (provider char.shipmates)
-- own crew only, SETTINGS SOCIAL "Officer ties" governs it (OFF = nothing); nil = nothing read, so the turn compiles as before
A.SHIPMATES.max = 900
function A.ShipmatesPromptFor(T)
    if A.CORPS_TIES and A.CORPS_TIES.on == false then return nil end
    local ctx = type(T) == "table" and T.ctx or nil
    if type(ctx) ~= "table" or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil end
    local r = A.ShipmatesFor(ctx)
    local line = r and A.ShipmatesLine(r, ctx.target) or nil
    if not line then return nil end
    if #line > A.SHIPMATES.max then
        local cut = line:sub(1, A.SHIPMATES.max)
        line = (cut:match("^(.*)[;,] ") or cut)
    end
    local heart = ""
    if A.CompanionList then
        local ok, l = pcall(A.CompanionList)
        heart = ok and A.ShipmatesHeart(l, ctx.target) or ""
    end
    return " SHIPMATES - who serves beside you right now, " .. line .. "." .. A.SHIPMATES.tail .. heart
end

-- ---------------------------------------------------------------- on the Commander's line (#569d method)
-- 1174/1175 live: Ya t'Pst named her crew from the briefing yet twice said "not attached to any wing" - her own earlier line in
-- the history outvoted one sentence in a 47,000-character briefing. Asked who is aboard or flies with her, or naming a shipmate,
-- the engine's answer rides on the question itself, the asked-about part first.
A.SHIPMATES.asks = { "aboard", "crew", "wing", "shipmate", "flying with", "fly with", "flies with", "who leads", "who's with",
    "who is with", "squadron", "who do you report", "who commands you", "your lead", "your commander", "serve with", "serving with" }
local function asksWing(low)
    for _, w in ipairs({ "wing", "flying with", "fly with", "flies with", "lead", "squadron", "report", "commands you", "commander" }) do
        if low:find(w, 1, true) then return true end
    end
    return false
end
-- pure: does the line ask about shipmates, or name one of them (a name part of 4+ letters)?
function A.ShipmatesAsked(text, r)
    local low = " " .. s(text):lower() .. " "
    for _, w in ipairs(A.SHIPMATES.asks) do if low:find(w, 1, true) then return true end end
    if type(r) ~= "table" then return false end
    local names = { s(r.captain), s(r.trader), type(r.home) == "table" and s(r.home.cap) or "" }
    for _, p in ipairs(type(r.crew) == "table" and r.crew or {}) do names[#names + 1] = p.n end
    for _, k in ipairs({ "cmdr" }) do if type(r[k]) == "table" then names[#names + 1] = r[k].cap end end
    for _, k in ipairs({ "subs", "peers" }) do
        for _, w in ipairs(type(r[k]) == "table" and r[k] or {}) do names[#names + 1] = w.cap end
    end
    for _, n in ipairs(names) do
        for part in s(n):lower():gmatch("[%a']+") do
            if #part >= 4 and low:find("%f[%a']" .. part:gsub("(%W)", "%%%1") .. "%f[^%a']") then return true end
        end
    end
    return false
end
-- pure: the attached fact, opening with what was asked
function A.ShipmatesFactLine(r, me, text)
    local line = A.ShipmatesLine(r, me)
    if not line then return nil end
    local parts = {}
    for seg in (line .. ". "):gmatch("(.-)%. ") do if seg ~= "" then parts[#parts + 1] = seg end end
    if asksWing(" " .. s(text):lower() .. " ") then
        local w, o = {}, {}
        for _, seg in ipairs(parts) do if seg:find("wing", 1, true) then w[#w + 1] = seg else o[#o + 1] = seg end end
        if #w == 0 then w[1] = "your ship flies in no wing: no other ship is assigned with yours" end
        for _, seg in ipairs(o) do w[#w + 1] = seg end
        parts = w
    end
    return "WHO SERVES WITH YOU RIGHT NOW (engine fact): " .. table.concat(parts, "; ") .. ". Your running order (holding,"
        .. " moving) does not change who you serve with."
end
-- 1176 live (Grem Otani, YGA-811): asked "what do you make of Lieutenant Tomas Reyes?" - nobody of that name exists - he
-- invented an opinion ("I've seen his decision-making wobble") with the stranger rule in his briefing. Replay of that request:
-- as sent 0/3, with this fact on the Commander's line 3/3 "I have no record of a Lieutenant Tomas Reyes". Only a person named
-- WITH A RANK OR POST is checked (a ranked name is one of ours or the military's), so lore figures named bare are left alone.
A.SHIPMATES.ranks = { "lance corporal", "petty officer", "lieutenant", "captain", "commander", "commodore", "admiral", "ensign",
    "sergeant", "corporal", "major", "colonel", "private", "marine", "pilot", "crewman", "midshipman", "specialist" }
-- a rank word before these is a unit or a place, not a person ("the Marine Corps", "Captain's Quarters")
A.SHIPMATES.notnames = { corps = true, command = true, fleet = true, station = true, wing = true, squadron = true, academy = true,
    guard = true, division = true, navy = true, service = true, quarters = true, deck = true, bridge = true, school = true, rank = true }
-- pure: the ranked names on the line that no one in `known` (a list of names) carries -> { "Lieutenant Tomas Reyes", ... }
function A.ShipmatesStrangers(text, known)
    text = s(text)
    local low = text:lower()
    local kn = {}
    for _, n in ipairs(type(known) == "table" and known or {}) do
        for part in s(n):lower():gmatch("[%a']+") do if #part >= 3 then kn[part] = true end end
    end
    local out, seen = {}, {}
    for _, rk in ipairs(A.SHIPMATES.ranks) do
        local from = 1
        while true do
            local a, b = low:find("%f[%a]" .. rk:gsub(" ", "%%s+") .. "%s+", from)
            if not a then break end
            from = b + 1
            local name = text:sub(b + 1):match("^(%u[%a']+%s+%u[%a']+)") or text:sub(b + 1):match("^(%u[%a']+)")
            local first = name and name:match("^(%u[%a']+)")
            if first and A.SHIPMATES.notnames[first:lower()] then name = nil end
            if name and not seen[name] then
                local knownHit = false
                for part in name:lower():gmatch("[%a']+") do if #part >= 3 and kn[part] then knownHit = true end end
                if not knownHit then seen[name] = true; out[#out + 1] = text:sub(a, b) .. name end
            end
        end
    end
    return out
end
function A.ShipmatesStrangerLine(names)
    if type(names) ~= "table" or #names == 0 then return nil end
    return "NOBODY YOU KNOW: there is no " .. table.concat(names, " and no ") .. " aboard your ship, in your wing or in your"
        .. " service record - you have never met or served with anyone of that name. Say plainly that you do not know them;"
        .. " never give an opinion of someone you do not know."
end
-- live: everyone this officer could know by name - shipmates, the wing, the officer corps, the speaker
local function knownNames(r, ctx)
    local k = { ctx.target }
    if type(r) == "table" then
        k[#k + 1] = s(r.captain)
        k[#k + 1] = s(r.trader)
        if type(r.home) == "table" then k[#k + 1] = s(r.home.cap) end
        for _, p in ipairs(type(r.crew) == "table" and r.crew or {}) do k[#k + 1] = p.n end
        if type(r.cmdr) == "table" then k[#k + 1] = r.cmdr.cap end
        for _, key in ipairs({ "subs", "peers" }) do for _, w in ipairs(type(r[key]) == "table" and r[key] or {}) do k[#k + 1] = w.cap end end
    end
    for _, list in ipairs({ A._corpsOfficersAll, A._corpsOfficers }) do
        for _, o in ipairs(type(list) == "table" and list or {}) do k[#k + 1] = o.name end
    end
    return k
end
-- live: the provider's gate, then the read
function A.ShipmatesFactsFor(ctx, text)
    if A.CORPS_TIES and A.CORPS_TIES.on == false then return nil end
    if type(ctx) ~= "table" or not (A.IsOwnCrew and A.IsOwnCrew(ctx)) then return nil end
    local r = A.ShipmatesFor(ctx)
    local stranger = A.ShipmatesStrangerLine(A.ShipmatesStrangers(text, knownNames(r, ctx)))
    local mates = (r and A.ShipmatesAsked(text, r)) and A.ShipmatesFactLine(r, ctx.target, text) or nil
    if stranger and mates then return stranger .. " | " .. mates end
    return stranger or mates
end

log("aic_shipmates.lua loaded")
