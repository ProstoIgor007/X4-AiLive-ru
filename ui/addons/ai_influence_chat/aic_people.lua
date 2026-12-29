-- aic_people.lua - #790 SPEC-4X-POWER-01 piece D, slice 1: VOICES AT COURT ("official-level social trust and reputation
-- linked to real council motions"; "a trusted merchant has persuasion and access, not magical command of votes";
-- validation 3: "named authorized officials with independent views respond to a proposal using real service history").
--
-- The people the player has really dealt with - foreign station managers, faction representatives, captains - are kept in
-- a small roster: who they are, whom they serve, their post, THEIR trust in him (the conversation card's own value, moved
-- by how he treated them) and what he really did with them (supply contracts at their station, a proposal they carried).
-- When their realm's council sits on a move about the player (his protection, his peace, an oath to him), up to three of
-- them are VOICES AT COURT: facts the leadership weighs. Never a vote count, never a verdict - the council decides.
-- A full civilian government (SPEC-GOVERNMENT-01) is a separate, unauthorized spec; this uses only what exists.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][PEOPLE] " .. tostring(m)) end end

A.PEOPLE = { KEEP = 60, VOICES = 3, ROLES = { manager = true, ["faction representative"] = true, ["head of state"] = true, captain = true },
    -- CLAUDE NONMIL-1 (Ken 2026-11-07 "The court"): voices are heard on EVERY move about the commander ("all"), or only on
    -- protection and peace as before ("protect") - SETTINGS POLITICAL > VASSALS p_voiceMoves; the court log keeps 24 sittings
    MOVES = "all", COURTKEEP = 24 }
A._people = A._people or { list = {} }
local TOKEN = "aic_people"
local meetingEpoch = 0

local function keepMeeting(list, meeting)
    for i, prior in ipairs(list) do
        if prior.token == meeting.token and prior.play == meeting.play then
            if prior.branch == meeting.branch and prior.at > meeting.at then return end
            table.remove(list, i)
            break
        end
    end
    list[#list + 1] = meeting
    while #list > A.PEOPLE.KEEP do table.remove(list, 1) end
end

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.meetings = A._people.meetings
    c.v, c.list = 1, A._people.list
    c.court = A._people.court   -- CLAUDE NONMIL-1: who was heard, at which sitting
    A.StoreCard(TOKEN, c)
end
function A.PeopleHydrate()
    if A._peopleHydrated or not A.LoadCard then return end
    A._peopleHydrated = true
    local readEpoch = meetingEpoch
    A.LoadCard(TOKEN, function(card)
        if readEpoch == meetingEpoch and type(card) == "table" and type(card.meetings) == "table" then
            local pending = A._people.meetings
            local meetings = {}
            for _, meeting in ipairs(card.meetings) do
                if type(meeting) == "table" and type(meeting.token) == "string" and type(meeting.at) == "number" then
                    keepMeeting(meetings, meeting)
                end
            end
            for _, meeting in ipairs(pending or {}) do keepMeeting(meetings, meeting) end
            A._people.meetings = meetings
        end
        if type(card) == "table" and type(card.list) == "table" then
            local mine = A._people.list
            A._people.list = {}
            for _, p in ipairs(card.list) do A._people.list[#A._people.list + 1] = p end
            for _, p in ipairs(mine) do A.PeopleUpsert(A._people.list, p) end
        end
        if type(card) == "table" and type(card.court) == "table" then   -- CLAUDE NONMIL-1
            local newer = A._people.court or {}
            A._people.court = {}
            for _, e in ipairs(card.court) do A._people.court[#A._people.court + 1] = e end
            for _, e in ipairs(newer) do A._people.court[#A._people.court + 1] = e end
        end
        log("people restored: " .. #A._people.list)
    end)
end

-- pure: insert or refresh one person (keyed by name + faction); the roster keeps the most recently met
function A.PeopleUpsert(list, p)
    for i, q in ipairs(list) do
        if q.name == p.name and q.fac == p.fac then
            for k, v in pairs(p) do if v ~= nil then q[k] = v end end
            table.remove(list, i)
            list[#list + 1] = q
            return q
        end
    end
    list[#list + 1] = p
    while #list > A.PEOPLE.KEEP do table.remove(list, 1) end
    return p
end

local function noteMeeting(ctx, fac, role, post)
    if ctx.courier or ctx._dev or type(ctx.target) ~= "string" or ctx.target == ""
        or (ctx.target_name and ctx.target_name ~= ctx.target) then return end
    local play, branch, seed, at = tostring(ctx.gbmeet or ""):match("^(%d+)~(%d+)~(-?%d+)~(%d+)$")
    if not play or play == "0" or branch == "0" or seed == "0"
        or seed ~= tostring(ctx.npc_seed or ctx.seed or "") then return end
    local scope = A.JournalStatus and A.JournalStatus()
    if not scope or play ~= scope.playId or branch ~= scope.branch then return end
    A._people.meetings = A._people.meetings or {}
    keepMeeting(A._people.meetings, {
        token = "npc" .. seed:gsub("%-", "m"), play = play, branch = branch, at = tonumber(at),
        fac = fac, name = ctx.target, role = role, post = post,
    })
end

-- live: one conversation turn with a foreign official -> the roster (only roles that hold a post in their realm)
function A.PeopleNote(ctx, card)
    if type(ctx) ~= "table" then return end
    local fac, role = tostring(ctx.real_facid or ""), tostring(ctx.role or "")
    if fac == "" or fac == "player" or fac == "xenon" or fac == "khaak" or not A.PEOPLE.ROLES[role] then return end
    if not A._peopleHydrated then A.PeopleHydrate() end
    local post
    if role == "manager" and type(A._supplyHere) == "table" and A._supplyHere.fac == fac then post = A._supplyHere.sname end
    if role == "captain" and ctx.npc_ship and tostring(ctx.npc_ship) ~= "" then post = tostring(ctx.npc_ship) end
    A.PeopleUpsert(A._people.list, { name = tostring(ctx.target or "?"), fac = fac, role = role, post = post,
        trust = tonumber(type(card) == "table" and card.trust or nil), d = (A.GameDay and A.GameDay()) or 0 })
    noteMeeting(ctx, fac, role, post)
    save()
end
-- live: something he really did with this person (kept short; the newest few)
function A.PeopleDid(name, fac, what)
    if not A._peopleHydrated then A.PeopleHydrate() end
    for _, q in ipairs(A._people.list) do
        if q.name == tostring(name) and q.fac == tostring(fac) then
            q.did = q.did or {}
            table.insert(q.did, 1, tostring(what))
            while #q.did > 3 do table.remove(q.did) end
            save()
            return true
        end
    end
    return false
end

local ROLE_WORD = { manager = "manager", ["faction representative"] = "representative of your realm", ["head of state"] = "sovereign of your realm", captain = "captain" }
local function trustWord(t)
    t = tonumber(t)
    if not t then return "unknown" end
    if t >= 30 then return "trusts the commander" elseif t >= 10 then return "well disposed to the commander" elseif t > -10 then return "undecided about the commander"
    elseif t > -30 then return "wary of the commander" end
    return "distrusts the commander"
end
-- pure: the voices for this realm, given the roster and the supply record -> lines (most trusted or distrusted first)
function A.PeopleVoices(fac, people, supply, n)
    local mine = {}
    for _, q in ipairs(people or {}) do if q.fac == fac then mine[#mine + 1] = q end end
    table.sort(mine, function(a, b) return math.abs(tonumber(a.trust) or 0) > math.abs(tonumber(b.trust) or 0) end)
    local out = {}
    for _, q in ipairs(mine) do
        if #out >= (n or A.PEOPLE.VOICES) then break end
        local deeds = {}
        for _, c in ipairs(supply or {}) do
            if q.role == "manager" and q.post and c.sname == q.post and c.fac == fac then
                deeds[#deeds + 1] = "the commander's " .. tostring(c.wname) .. " supply contract with that station: " .. (c.met or 0) .. " of " .. (c.k or 0) .. " hours met"
                    .. (((c.short or 0) > 0) and (", " .. c.short .. " short") or "") .. ((c.state ~= "active") and (" (" .. tostring(c.ended) .. ")") or "")
            end
        end
        for _, d in ipairs(q.did or {}) do deeds[#deeds + 1] = d end
        out[#out + 1] = q.name .. ", " .. (ROLE_WORD[q.role] or q.role) .. (q.post and (" of " .. q.post) or "") .. ": " .. trustWord(q.trust)
            .. ((tonumber(q.trust)) and (" (trust " .. string.format("%+d", math.floor(q.trust)) .. ")") or "")
            .. ((#deeds > 0) and ("; " .. table.concat(deeds, "; ")) or "")
    end
    return out
end
-- CLAUDE NONMIL-1 pure: the same people PeopleVoices picks, as rows for the screen (name, role, post, trust, deeds) -
-- the prompt's own words above stay as they were
function A.PeopleVoiceRows(fac, people, supply, n)
    local mine = {}
    for _, q in ipairs(people or {}) do if q.fac == fac then mine[#mine + 1] = q end end
    table.sort(mine, function(a, b) return math.abs(tonumber(a.trust) or 0) > math.abs(tonumber(b.trust) or 0) end)
    local out = {}
    for _, q in ipairs(mine) do
        if n and #out >= n then break end
        local deeds = {}
        for _, c in ipairs(supply or {}) do
            if q.role == "manager" and q.post and c.sname == q.post and c.fac == fac then
                deeds[#deeds + 1] = "your " .. tostring(c.wname) .. " supply contract with that station: " .. (c.met or 0) .. " of " .. (c.k or 0) .. " hours met"
                    .. (((c.short or 0) > 0) and (", " .. c.short .. " short") or "") .. ((c.state ~= "active") and (" (" .. tostring(c.ended) .. ")") or "")
            end
        end
        -- the deeds are written for the council ("the commander's proposal ... to you"); the screen speaks to the player
        for _, d in ipairs(q.did or {}) do
            deeds[#deeds + 1] = (tostring(d):gsub("the commander's", "your"):gsub("the commander", "you"):gsub(" to you$", " to their council"))
        end
        out[#out + 1] = { name = q.name, role = q.role, post = q.post, trust = tonumber(q.trust), deeds = deeds, d = q.d }
    end
    return out
end
-- CLAUDE NONMIL-1 getter for INFLUENCE > THE COURT: one realm's people (all, strongest view first) and the sittings where
-- they were heard (newest first) - read only
function A.PeopleCourt(fac)
    if not A._peopleHydrated then A.PeopleHydrate() end
    local log_ = {}
    for i = #(A._people.court or {}), 1, -1 do
        local e = A._people.court[i]
        if type(e) == "table" and e.fac == fac then log_[#log_ + 1] = e end
    end
    return { people = A.PeopleVoiceRows(fac, A._people.list, A._supply and A._supply.list), heard = log_ }
end

-- the council's block: only when a move about the player is on the table
local PLAYER_MOVES = { accept_protection = true, refuse_protection = true, renounce_protection = true, accept_peace = true, refuse_peace = true }
function A.PeopleCourtBlock(fac, legal)
    local about = false
    local kinds = {}
    for _, a in ipairs(legal or {}) do
        if a.target == "player" and (A.PEOPLE.MOVES ~= "protect" or PLAYER_MOVES[a.kind]) then about = true; kinds[#kinds + 1] = tostring(a.kind) end
    end
    if not about then return "" end
    if not A._peopleHydrated then A.PeopleHydrate() end
    local v = A.PeopleVoices(fac, A._people.list, A._supply and A._supply.list)
    if #v == 0 then return "" end
    log("COURT " .. fac .. ": " .. #v .. " voice(s) before the council")
    -- CLAUDE NONMIL-1: keep who was heard, on what, and when (INFLUENCE > THE COURT pairs it with the council record)
    A._people.court = A._people.court or {}
    local okT, tNow = pcall(function() return GetCurTime and GetCurTime() end)   -- the council record's own clock (pairs the sitting)
    A._people.court[#A._people.court + 1] = { fac = fac, at = (A.GameSeconds and A.GameSeconds()) or 0, t = okT and tonumber(tNow) or nil, d = (A.GameDay and A.GameDay()) or 0,
        kinds = kinds, v = A.PeopleVoiceRows(fac, A._people.list, A._supply and A._supply.list, #v) }
    while #A._people.court > (A.PEOPLE.COURTKEEP or 24) do table.remove(A._people.court, 1) end
    save()
    return "\nVOICES AT YOUR COURT - your own people who have dealt with the commander, and what they really did with the commander (their views"
        .. " are theirs; weigh them as a leader would, they do not decide for you):\n- " .. table.concat(v, "\n- ")
end

if RegisterEvent then
    RegisterEvent("AIChat.mod_reset", function()
        meetingEpoch = meetingEpoch + 1
        A._people.meetings = nil
    end)
end
if A.GuardStore then A.GuardStore(TOKEN, save, A.PeopleHydrate) end   -- #781 never write before the read
-- #796 read at load, not at the first council (live: Argon's council sat right after a /reloadui, its first read started
-- the async load and the voices arrived too late - the council decided without them)
pcall(A.PeopleHydrate)
log("aic_people.lua loaded")
