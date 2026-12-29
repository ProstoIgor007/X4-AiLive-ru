-- aic_governor.lua - THE GOVERNOR THINKS (#531, SPEC-411 slice 5 "redirect-only tasking").
--
-- Ken: "delegate authority of entire sectors ... to a sector commander ... political, military and economic
-- authority" and "run fleet, military and economic operations without reminders." #530 seated the governor and
-- made him know it; this is what he does all day.
--
-- Every 5 minutes MD (md/ai_influence_chat.xml Gov_review) reads each active governor's sectors from the engine:
-- the ships the player ASSIGNED TO HIS STATION (#531b: scope is explicit, SPEC-411 2.3 - live, "every unassigned ship
-- in the sector" handed him 27 parked capital ships and he sent all 27 on patrol), which are idle, what they are
-- doing, and what is hostile in his sectors. When something needs deciding (an idle ship or a hostile) he gets one short
-- question and answers with orders by ship ID. Nothing is spawned and no ownership changes (SPEC-411 §1).
--
-- Floor model (GPT-OSS-120B): the model chooses; the code decides what is legal. A step survives only if its ship
-- is on HIS roster, its verb is on the governor's list, its sector is one he governs, and it does not send a
-- miner or trader to fight. One order per ship, at most 4 ships per review. Every drop is logged with its reason.
--
-- Dispatch is per ship with the ship's OWN idcode as cmdid - the proven autonomous path (#389a): a station cannot
-- be the order speaker (no pilot, and the step loop defaults to the speaker), so each ship speaks for itself.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local okffi, ffi = pcall(require, "ffi")
local C = okffi and ffi.C or nil
local function cdef(d) if okffi then pcall(ffi.cdef, d) end end
cdef("typedef uint64_t UniverseID;")
cdef("bool IsSupplyManual(UniverseID containerid, const char* type);")
cdef("void SetSupplyManual(UniverseID containerid, const char* type, bool onoff);")
cdef("bool GetContainerWareIsBuyable(UniverseID containerid, const char* wareid);")
cdef("void SetContainerWareIsBuyable(UniverseID containerid, const char* wareid, bool allowed);")
cdef("int32_t GetContainerBuyLimit(UniverseID containerid, const char* wareid);")
cdef("bool HasContainerBuyLimitOverride(UniverseID containerid, const char* wareid);")
cdef("void SetContainerBuyLimitOverride(UniverseID containerid, const char* wareid, int32_t amount);")

local function log(msg)
    if DebugError then DebugError("[AICHAT][GOV] " .. tostring(msg)) end
end

-- ---------------------------------------------------------------- pure functions (govgate_test.py)

-- #670 THE GOVERNOR IS A CIVIL AUTHORITY (Ken 2026-10-23: "the governor is commanding military assets, the governor needs
-- a defined role with limitations ... Military assets are not free for governors to command. They can make requests to
-- the military"). His verbs are civil: shelter a civilian ship at his station, hold it, set a miner mining or a trader
-- trading. Fighters, warships and squadron officers answer to the military chain even when docked at his station - he
-- cannot task them. When security needs force he files a REQUEST to military command (the player), deduplicated.
local GOV_VERBS = {
    move_to = "civil", hold = "civil",
    automine = "miner", autotrade = "trader", prospect = "miner",
}
AI_Influence.GOV_VERBS = GOV_VERBS
-- military orders: never his to give (named so the drop reason says what to do instead)
local MILITARY_VERBS = { patrol = true, police = true, attack = true, escort = true, guard = true, delegate = true, protect = true }
AI_Influence.GOV_MILITARY_VERBS = MILITARY_VERBS
-- a roster ship that belongs to the military chain
function AI_Influence.GovIsMilitary(s)
    return type(s) == "table" and (s.officer or s.role == "fighter" or s.role == "warship") or false
end
local SECTOR_VERBS = { move_to = true, prospect = true }

function AI_Influence.GovProspectEnabled()
    return (AI_Influence.GovActMode and AI_Influence.GovActMode() or 0) >= 1
end
-- #531b one review re-tasks at most this many ships (live: the first review sent 27 at once)
local MAX_PER_REVIEW = 4
AI_Influence.GOV_MAX_PER_REVIEW = MAX_PER_REVIEW

-- roster lines are Fleet_roster's shape plus the ship's sector:
--   "ABC-123 Name (miner) order=MiningRoutine_Basic IDLE PLAYER-TASKED sector=[Argon Prime] cargo=[...]; "
function AI_Influence.GovRosterParse(roster)
    local ships, byId = {}, {}
    for entry in string.gmatch(tostring(roster or ""), "([^;]+)") do
        local id = string.match(entry, "^%s*(%u%u%u%-%d%d%d)")
        if id and not byId[id] then
            -- the ROLE TAG, not the first parenthesis: "Manorina (Mineral) Vanguard (miner)" is a miner
            local role, at = "other", nil
            for _, r in ipairs({ "miner", "trader", "fighter", "warship", "ship" }) do
                at = string.find(entry, " (" .. r .. ")", 1, true)
                if at then role = r break end
            end
            local s = {
                id = id,
                name = at and string.match(string.sub(entry, 1, at - 1), "^%s*%S+%s+(.-)%s*$")
                    or string.match(entry, "^%s*%S+%s+(.-)%s+order=") or "",
                role = role,
                order = string.match(entry, "order=(%S+)") or "none",
                idle = string.find(entry, " IDLE", 1, true) ~= nil,
                officer = string.find(entry, " OFFICER", 1, true) ~= nil,
                playerTasked = string.find(entry, " PLAYER-TASKED", 1, true) ~= nil,
                sector = string.match(entry, "sector=%[(.-)%]") or "",
                skill = tonumber(string.match(entry, "skill=(%d+)")),
                probes = tonumber(string.match(entry, "probes=(%d+)")),
            }
            ships[#ships + 1] = s
            byId[id] = s
        end
    end
    return ships, byId
end

local function norm(s) return (tostring(s or ""):lower():gsub("%s+sector$", ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- a sector the model named -> the canonical name of one he governs, or nil
function AI_Influence.GovSectorMatch(name, sectors)
    local n = norm(name)
    if n == "" then return nil end
    for _, s in ipairs(sectors or {}) do
        local c = norm(s)
        if c ~= "" and (n == c or n:find(c, 1, true) or c:find(n, 1, true)) then return s end
    end
    return nil
end

-- "Argon Prime + Grand Exchange I" -> { "Argon Prime", "Grand Exchange I" }
function AI_Influence.GovSectorList(names)
    local out = {}
    for part in (tostring(names or "") .. " + "):gmatch("(.-)%s%+%s") do
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        if part ~= "" then out[#out + 1] = part end
    end
    return out
end

function AI_Influence.GovOverruledMap(raw)
    if type(raw) == "table" then return raw end
    local out = {}
    for tok in string.gmatch(tostring(raw or ""), "([^,;]+)") do
        local sid, v = tok:match("^%s*(%u%u%u%-%d%d%d):([%a_]+)%s*$")
        if sid and v then
            local id = sid:upper()
            out[id] = out[id] or {}
            out[id][v:lower()] = true
        end
    end
    return out
end

-- THE LEGALITY GATE. Returns the surviving steps (who = a roster ID, sector canonical) and the drop reasons.
function AI_Influence.GovFilterOrders(orders, roster, sectors, overruled)
    local _, byId = AI_Influence.GovRosterParse(roster)
    local ov = AI_Influence.GovOverruledMap(overruled)
    local byName = {}
    -- a name two ships share names neither (false), so the model cannot task "Nova Vanguard" and get a random one
    for id, s in pairs(byId) do
        if s.name ~= "" then
            local k = s.name:lower()
            byName[k] = (byName[k] == nil) and id or false
        end
    end
    local out, why, taken = {}, {}, {}
    -- #536c an escort target of his that sits outside his sectors
    local function tgtOutside(target)
        local tid = tostring(target or ""):match("%u%u%u%-%d%d%d")
        local t = tid and byId[tid]
        return t ~= nil and t.sector ~= "" and not AI_Influence.GovSectorMatch(t.sector, sectors)
    end
    for _, o in ipairs(type(orders) == "table" and orders or {}) do
        if type(o) == "table" then
            local verb = tostring(o.verb or ""):lower()
            local raw = tostring(o.who or "")
            local id = raw:match("%u%u%u%-%d%d%d") or byName[raw:lower()] or nil
            local ship = id and byId[id]
            local kind = GOV_VERBS[verb]
            -- #531e the order's engine skill floor, checked BEFORE dispatch (live: police to a skill-0 pilot, refused by MD)
            local _ord = AI_Influence.VERB_ORDER and AI_Influence.VERB_ORDER[verb]
            local req = (_ord and AI_Influence.OrderRequiredSkill) and AI_Influence.OrderRequiredSkill(_ord) or nil
            if MILITARY_VERBS[verb] then
                why[#why + 1] = verb .. " " .. raw .. ": a military order - not yours to give; file a request to military command"
            elseif not kind then
                why[#why + 1] = verb .. " " .. raw .. ": not a governor's verb"
            elseif verb == "prospect" and not AI_Influence.GovProspectEnabled() then
                why[#why + 1] = verb .. " " .. raw .. ": prospecting is OFF in governor settings"
            elseif byName[raw:lower()] == false then
                why[#why + 1] = verb .. " " .. raw .. ": more than one ship has that name - use the ID"
            elseif not ship then
                why[#why + 1] = verb .. " " .. raw .. ": not on your roster"
            elseif AI_Influence.GovIsMilitary(ship) then
                why[#why + 1] = verb .. " " .. id .. ": a military ship - it answers to military command, not to you; file a request"
            elseif ov[id] and ov[id][verb] then
                why[#why + 1] = verb .. " " .. id .. ": recently countermanded (cooldown active - do not reissue)"
            -- #536c his authority is his sectors (live: an attack chased a Terran destroyer into Hatikvah's Choice I, and
            -- the urgent review sent Slamer's Colossus out after it). Fighting outside them is not his call; bringing
            -- the ship home (move_to) is.
            elseif verb == "attack" and ship.sector ~= "" and not AI_Influence.GovSectorMatch(ship.sector, sectors) then
                why[#why + 1] = verb .. " " .. id .. ": it is in " .. ship.sector .. ", outside your sectors - bring it home with move_to"
            elseif (verb == "escort" or verb == "guard") and tgtOutside(o.target) then
                why[#why + 1] = verb .. " " .. id .. ": " .. tostring(o.target) .. " is outside your sectors - bring it home with move_to"
            elseif (kind == "miner" or kind == "trader") and ship.role ~= kind then
                why[#why + 1] = verb .. " " .. id .. ": not a " .. kind
            elseif verb == "prospect" and ship.playerTasked then
                why[#why + 1] = verb .. " " .. id .. ": carrying player orders (PLAYER-TASKED)"
            elseif verb == "prospect" and ship.order == "Prospect" then
                why[#why + 1] = verb .. " " .. id .. ": already prospecting"
            elseif verb == "prospect" and (not ship.skill or ship.skill < math.max(60, req or 60)) then
                local prReq = math.max(60, req or 60)
                why[#why + 1] = verb .. " " .. id .. ": pilot skill " .. tostring(ship.skill or 0) .. " is below the " .. prReq .. " Prospect requires"
            elseif verb == "prospect" and (not ship.probes or ship.probes < 1) then
                why[#why + 1] = verb .. " " .. id .. ": no resource probes aboard"
            elseif req and req > 0 and ship.skill and ship.skill < req then
                why[#why + 1] = verb .. " " .. id .. ": pilot skill " .. ship.skill .. " is below the " .. req .. " this order needs"
            elseif #out >= (AI_Influence.GOV_MAX_PER_REVIEW or MAX_PER_REVIEW) then   -- SETTINGS (aic_tune.lua), read at use
                why[#why + 1] = verb .. " " .. id .. ": this review already re-tasked " .. (AI_Influence.GOV_MAX_PER_REVIEW or MAX_PER_REVIEW) .. " ships"
            elseif taken[id] then
                why[#why + 1] = verb .. " " .. id .. ": second order to the same ship"
            elseif kind == "combat" and (ship.role == "miner" or ship.role == "trader") then
                why[#why + 1] = verb .. " " .. id .. ": a " .. ship.role .. " is not sent to fight"
            elseif kind == "officer" and not ship.officer then
                why[#why + 1] = verb .. " " .. id .. ": commands no ships - task it directly"
            elseif kind == "officer" and tostring(o.text or o.order or ""):gsub("%s", "") == "" then
                why[#why + 1] = verb .. " " .. id .. ": no mission text"
            else
                local c = {}
                for k, v in pairs(o) do c[k] = v end
                c.verb, c.who = verb, id
                c.text = (kind == "officer") and tostring(o.text or o.order):sub(1, 600) or nil
                local ok = true
                if SECTOR_VERBS[verb] then
                    local named = tostring(o.sector or "")
                    local m = AI_Influence.GovSectorMatch(named, sectors)
                    if named ~= "" and not m then
                        why[#why + 1] = verb .. " " .. id .. ": " .. named .. " is outside your sectors"
                        ok = false
                    else
                        c.sector = m or AI_Influence.GovSectorMatch(ship.sector, sectors) or (sectors or {})[1] or ""
                    end
                else
                    c.sector = nil
                end
                if verb == "patrol" or verb == "police" or verb == "move_to" or verb == "hold" or verb == "prospect" then c.target = nil end
                if ok then
                    taken[id] = true
                    out[#out + 1] = c
                end
            end
        end
    end
    return out, why
end

-- #531d THE GRANT. Authority is a registry, not the vanilla tree (SPEC-411 §1b, locked): the player puts ships under his
-- governor in words, and takes them back the same way. Read deterministically; MD resolves the IDs / names against the
-- player's own ships and keeps the registry (Cards.$governors.{k}.$assets).
--   "I'm placing the Minotaur Vanguard squadron under your command."   "Take back YLK-656 and BBY-083."
local GRANT_PAT = {
    "plac%a* (.-) under your", "put%a* (.-) under your", "assign%a* (.-) to you", "hand%a* over (.-) to you",
    "giv%a* you (.-)[%.!;]", "giv%a* you (.-)$", "(.-) %a+ yours to command", "(.-) %a+ now under your",
}
local REVOKE_PAT = {
    "tak%a* back (.-)[%.!;]", "tak%a* back (.-)$", "releas%a* (.-) from your", "remov%a* (.-) from your",
    "withdraw%a* (.-) from your", "(.-) %a+ no longer under your",
}
local function cleanNames(s)
    local out = {}
    s = tostring(s or ""):gsub("%u%u%u%-%d%d%d", "")
    for part in (s:gsub("%s+and%s+", ","):gsub("%s*,%s*", ",") .. ","):gmatch("([^,]*),") do
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        part = part:gsub("^[Tt]he%s+", ""):gsub("^[Mm]y%s+", ""):gsub("^[Oo]ur%s+", ""):gsub("^[Aa]ll%s+", "")
        for _, w in ipairs({ "squadron", "squad", "ships", "ship", "fleet", "wing", "group", "flight" }) do
            part = part:gsub("%s+" .. w .. "$", "")
        end
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        local ADDRESS = { governor = 1, sir = 1, commander = 1, manager = 1, ["mr. governor"] = 1 }
        if part ~= "" and #part <= 40 and not ADDRESS[part:lower()] and not part:lower():find("^i'?m?%s") then
            -- the name as typed, title-cased (MD compares knownname exactly)
            local tc = part:gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)
            out[#out + 1] = tc
            -- "the Dragon Raiders" are ships called "Dragon Raider"
            if tc:match("[^s]s$") then out[#out + 1] = tc:sub(1, -2) end
        end
    end
    return out
end
function AI_Influence.GovGrantCommand(text)
    local t = tostring(text or "")
    local low = t:lower()
    -- appointing / dismissing is GovernorCommand's; "Governor, ..." as a form of address is not
    if AI_Influence.GovernorCommand and AI_Influence.GovernorCommand(t) then return nil end
    -- match on the lowercase text, keep the player's own casing of the captured phrase (same positions)
    local function grab(pats)
        for _, p in ipairs(pats) do
            local cap = low:match(p)
            if cap and cap ~= "" then
                local s = low:find(cap, 1, true)
                return s and t:sub(s, s + #cap - 1) or cap
            end
        end
    end
    local kind, phrase = nil, nil
    if low:find("your command", 1, true) or low:find("take back", 1, true) or low:find("taking back", 1, true)
        or low:find("from your", 1, true) or low:find("no longer under", 1, true) then
        phrase = grab(REVOKE_PAT)
        if phrase then kind = "revoke" end
    end
    if not kind then
        phrase = grab(GRANT_PAT)
        if phrase then kind = "grant" end
    end
    if not kind then return nil end
    local ids = {}
    for id in t:gmatch("%a%a%a%-%d%d%d") do ids[#ids + 1] = id:upper() end
    local names = (#ids == 0) and cleanNames(phrase) or {}
    if #ids == 0 and #names == 0 then return nil end
    return { kind = kind, ids = ids, names = names }
end

-- one payload per ship: the ship speaks for itself (cmdid = its own idcode, recipient = self)
function AI_Influence.GovPayloads(orders, build, home)
    build = build or AI_Influence.BuildOrderPayload
    local list = {}
    for _, o in ipairs(orders or {}) do
      if o.verb ~= "delegate" then   -- #536 a mission goes by gov_delegate, not as a ship order
        local p = build({ o }, o.who)
        p.src = "gov"   -- SPEND A: his autotrade is the governor's decision (P9), not the ship's own initiative (MD Spend_gate)
        if home and home.gid and home.gid ~= "" then p.govid = tostring(home.gid) end
        for k = 1, (p.n or 0) do
            p["h" .. k] = ""
            -- #536b a governor's move_to is "come in to my station" (live: a sector-only move_to was REJECTED -
            -- "no resolved target object" - and "pulling AWA-470 to safety" did nothing). Station by idcode,
            -- searched galaxy-wide, so no sector is sent.
            if p["v" .. k] == "move_to" and home and home.gid and home.gid ~= "" then
                p["g" .. k] = tostring(home.gid)
                p["t" .. k] = tostring(home.station or ""):sub(1, 60)
                p["s" .. k] = ""
            elseif p["v" .. k] == "prospect" then
                if home and home.gid and home.gid ~= "" then
                    p["g" .. k] = tostring(home.gid)
                end
                p["t" .. k] = ""
                p["sk" .. k] = math.max(60, tonumber(p["sk" .. k]) or 60)
                p["j" .. k] = math.max(0, math.floor(tonumber(AI_Influence.GOV_SECTORS) or 2) - 1)
            end
        end
        if (p.n or 0) > 0 then list[#list + 1] = p end
      end
    end
    return list
end

-- #670d pure: the player asking a governor for military action in chat -> the verb named, else nil
local MIL_ASK = { "patrol", "attack", "engage", "intercept", "escort", "police", "guard", "defend", "sortie", "hunt", "scramble" }
-- CODEX GB3: a warning consumes the existing question judgement and clause boundaries;
-- it does not alter the judgement, dice, recovery setting or dispatch authority.
local function militaryWord(text)
    local t = " " .. tostring(text or ""):lower() .. " "
    for _, v in ipairs(MIL_ASK) do
        if t:find("[^%a]" .. v .. "[^%a]") or t:find("[^%a]" .. v .. "ing[^%a]") or t:find("[^%a]" .. v .. "s[^%a]") then return v end
    end
end
local GOV_DIRECTIVE = { send=true, dispatch=true, order=true, have=true, task=true, tell=true, make=true, launch=true }
local GOV_FILLER = { ["and"]=true, ["then"]=true, please=true, kindly=true, now=true, also=true }
function AI_Influence.GovMilitaryAsk(text, ctx)
    local A = AI_Influence
    local att = type(ctx) == "table" and ctx._att
    local question = type(att) == "table" and att.text == text and att.non == "question"
    -- CODEX GB3: "Report on our patrols" is an information read even when the dice owner
    -- calls its imperative an order. Change only this warning, never that owner's roll.
    if A.InfoRequest then question = question or A.InfoRequest(text, true) end
    if question and A.PhraseSegments and A.PhraseNorm and A.InfoRequest then
        -- A whole-turn information read can describe only the first sentence.
        -- Keep a later explicit military directive; a later civilian directive is not one.
        for _, clause in ipairs(A.PhraseSegments(A.PhraseNorm(text))) do
            local verb = militaryWord(clause.t)
            if verb and not A.InfoRequest(clause.t .. (clause.d or ""), true) then
                local i = 1
                while GOV_FILLER[clause.w[i]] do i = i + 1 end
                local first = clause.w[i]
                if (first == "can" or first == "could" or first == "would" or first == "will")
                    and clause.w[i + 1] == "you" then first = clause.w[i + 2] end
                if GOV_DIRECTIVE[first] or first == verb then return verb end
            end
        end
        return nil
    end
    return militaryWord(text)
end

-- #670 pure: his roster in two parts - the civilian ships he tasks, and the military ships at his station he may only see
function AI_Influence.GovRosterBlock(roster)
    local civ, mil = {}, {}
    for entry in string.gmatch(tostring(roster or ""), "([^;]+)") do
        local line = entry:gsub(" cargo=%[[^%]]*%]", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" then
            local ships = AI_Influence.GovRosterParse(line)
            if ships[1] and AI_Influence.GovIsMilitary(ships[1]) then mil[#mil + 1] = line else civ[#civ + 1] = line end
        end
    end
    return "\n\nCIVILIAN SHIPS THE PLAYER ASSIGNED TO YOUR STATION - yours to task (ID, name, role, current order, where):\n"
        .. ((#civ > 0) and table.concat(civ, "\n") or "none")
        .. ((#mil > 0) and ("\n\nMILITARY SHIPS AT YOUR STATION - NOT yours to command (they answer to military command; for your"
            .. " awareness only):\n" .. table.concat(mil, "\n")) or "")
end

-- #670 pure: a request to military command is news once - the same request is not repeated within the hour, and no
-- request follows another within 30 minutes. Returns due, the cleaned text.
AI_Influence.GOV_REQUEST = { SAME = 3600, ANY = 1800 }
function AI_Influence.GovRequestDue(last, t, text)
    local s = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return false, "" end
    if type(last) ~= "table" then return true, s end
    local C = AI_Influence.GOV_REQUEST
    local age = (tonumber(t) or 0) - (tonumber(last.t) or 0)
    local key = s:lower():gsub("[^%a%d ]", ""):sub(1, 48)
    if age < C.ANY then return false, s end
    if key == last.key and age < C.SAME then return false, s end
    return true, s
end

-- ============================================================================================================================
-- #912 M3 (SPEC-912 / ALL MODES): THE GOVERNOR'S REVIEW, COMPILED. Governors are 12% of every prompt token live (2026-10-28)
-- and their review was built inline in GovPrompt. Its build is moved here VERBATIM - one provider per piece of the prompt -
-- and the compiler (aic_compiler.lua CompileDecisionEnvironment) runs the plan; GovPrompt keeps its signature and returns the
-- compiled text. This file loads before aic_compiler.lua, so the pieces are registered on the first review (govRegister).
-- Gate: tools/govparitygate_test.py, every census fixture (tools/govcensus.py) byte for byte against the pre-migration
-- baseline (tools/gov_baseline.json).
-- ============================================================================================================================
-- CODEX GOV-STEWARD-1 S1: consume the existing bounded reader; it owns engine reads and unavailable/known-zero semantics.
function AI_Influence.GovStationRead(gid, scope)
    if type(AI_Influence.StewardOn) ~= "function" or not AI_Influence.StewardOn()
        or type(AI_Influence.GovStationPicture) ~= "function" then return nil end
    local ok, pic = pcall(AI_Influence.GovStationPicture, gid, scope)
    if ok and type(pic) == "table" and pic.available == true then return pic end
    return nil
end
function AI_Influence.GovStationWords(pic)
    if type(pic) ~= "table" or pic.available ~= true or type(AI_Influence.StewardLines) ~= "function" then return "" end
    local ok, text = pcall(AI_Influence.StewardLines, pic)
    return (ok and type(text) == "string") and text or ""
end
local function onGovConversationScope(_, raw)
    local ctx = AI_Influence._lastCtx
    -- The native open wire calls this before the menu's first turn has added the role alias.
    if type(raw) ~= "string" or type(ctx) ~= "table" or (ctx.npc_role or ctx.role) ~= "manager"
        or ctx.real_facid ~= "player" or not AI_Influence.ResolveNpcToken then return end
    local seed, seat, tail = raw:match("^(-?%d+)|([^|]*)(.*)$")
    if not seed or AI_Influence.ResolveNpcToken(ctx) ~= "npc" .. seed:gsub("%-", "m") then return end
    -- An empty or malformed native seat clears any previous station evidence in this conversation.
    ctx._govStationScope = false
    if seat == "" or not seat:match("^[%w%-]+$") or not tail:match("^|[^|]+") then return end
    local sectors = {}
    for name in tail:gmatch("|([^|]+)") do sectors[#sectors + 1] = name end
    if #sectors <= 3 then ctx._govStationScope = { station = seat, sectors = sectors } end
end

function AI_Influence.GovStationConversation(token, ctx)
    -- Station reports controls unsolicited publication. The station watch owns knowledge when asked.
    local scope = ctx and ctx._govStationScope
    if scope == false then return "" end
    if scope then
        return AI_Influence.GovStationWords(AI_Influence.GovStationRead(scope.station, scope.sectors))
    end
    if type(token) ~= "string" or token == "" or type(AI_Influence.OfficeWarrant) ~= "function" then return "" end
    local ok, warrant = pcall(AI_Influence.OfficeWarrant, "governor", "player")
    if not ok or type(warrant) ~= "table" or type(warrant.available) ~= "table"
        or warrant.available.office ~= true or warrant.available.holders ~= true then return "" end
    for _, holder in ipairs(warrant.holders or {}) do
        if holder.token == token then
            local names = {}
            for _, sector in ipairs(holder.sectors or {}) do
                if type(sector) ~= "table" or type(sector.name) ~= "string" or sector.name == "" then return "" end
                names[#names + 1] = sector.name
            end
            if #names == 0 then return "" end
            -- The office snapshot supplies names; no parsed mandate or invented governor station ID.
            return AI_Influence.GovStationWords(AI_Influence.GovStationRead(nil, names))
        end
    end
    return ""
end
function AI_Influence.GovStationQuestion(text)
    local line = tostring(text or ""):lower():gsub("[^%w%s]", " "):gsub("^%s*governor%s+", "")
    local first = line:match("^%s*(%a+)")
    local ask = first == "what" or first == "which" or first == "how" or first == "do"
        or first == "are" or first == "is" or first == "tell" or first == "report" or first == "show"
        or first == "list" or first == "can" or first == "could"
    if not ask then return false end
    local station = line:find("%f[%a]stations?%f[%A]") or line:find("%f[%a]outposts?%f[%A]")
        or line:find("%f[%a]wharfs?%f[%A]") or line:find("%f[%a]shipyards?%f[%A]")
        or line:find("%f[%a]cargo drones?%f[%A]")
    return station and (line:find("%f[%a]needs?%f[%A]") or line:find("%f[%a]problems?%f[%A]")
        or line:find("%f[%a]upkeep%f[%A]") or line:find("%f[%a]shortages?%f[%A]")
        or line:find("%f[%a]wrong%f[%A]") or line:find("%f[%a]status%f[%A]")) ~= nil
end
-- END CODEX GOV-STEWARD-1 S1

local GR = {}
GR["gov.identity"] = function(T)
    local f = T.f
    return "You are " .. tostring(f.gov or "the station manager") .. ", manager of " .. tostring(f.station or "a station")
        .. " and the player's appointed GOVERNOR of " .. tostring(f.sectors or "") .. "."
        .. (AI_Influence.PostActionScope and AI_Influence.PostActionScope("manager") or "")
end
GR["gov.mandate"] = function(T)
    return " The player's mandate to you, in his words: \"" .. tostring(T.f.mandate or "") .. "\"."
end
GR["gov.role"] = function(T)
    -- CODEX GB3: the same generated warrant that the reference and conversation use.
    if AI_Influence.OfficeWarrantBlock then
        local warrant = AI_Influence.OfficeWarrantBlock(T.token, "review", T.ctx)
        if warrant ~= "" then return warrant .. " This is your own periodic review - you are not talking to anyone." end
    end
    return " YOUR ROLE (#670): you are the CIVIL authority of those sectors - their trade, mining, your station and the safety"
        .. " of civilian shipping - and you act on your own judgement without waiting to be told. You do NOT command military"
        .. " ships: fighters, warships and squadron officers answer to the player's military command, even when they are"
        .. " assigned to your station. When security needs force, you file ONE request to military command: what you need,"
        .. " where, and why. This is your own periodic review - you are not talking to anyone."
end
GR["gov.urgent"] = function(T)
    local f = T.f
    if not (f.urgent and f.urgent ~= "") then return nil end
    return "\n\nURGENT - " .. f.urgent .. ". Decide NOW: bring civilian ships in to your station"
        .. " (move_to), and if force is needed file a military request."
end
GR["gov.situation"] = function(T)
    local f = T.f
    return "\n\nSITUATION (engine facts, not reports): " .. tostring(f.hostn or "0") .. " ship(s) hostile to the player in your sectors"
        .. ((f.hosttxt and f.hosttxt ~= "") and (" (" .. f.hosttxt .. ")") or "") .. "; "
        .. tostring(f.idle or "0") .. (tostring(f.reqonly or "") == "1"
            and " civilian ships are available for you to task." or " of the player's ships there are IDLE.")
end
-- GEMINI SECTOR-ROLES-1: nil when empty so gov_baseline.json parity stays byte-for-byte unchanged
GR["gov.sectorroles"] = function(T)
    return (AI_Influence.SectorRoleGovernorBlock and AI_Influence.SectorRoleGovernorBlock(T.f and T.f.sectors)) or nil
end
-- GEMINI SPEC-WORKFORCE-MIGRATION-1: nil when empty/OFF so gov_baseline.json parity stays byte-for-byte unchanged
GR["gov.workforce"] = function(T)
    return (AI_Influence.WorkforceGovernorBlock and AI_Influence.WorkforceGovernorBlock(T.f and T.f.sectors)) or nil
end
-- GOV-Q1 (Ken 2026-10-29): a governor with no ships is asked only whether to REQUEST security - he commands nobody
GR["gov.noships"] = function(T)
    if tostring(T.f.reqonly or "") ~= "1" then return nil end
    return "\n\nYOU COMMAND NO SHIPS: none are under your governorship, so you can order nobody - leave \"orders\" empty."
        .. " Your sectors' security is still yours to answer for: if the hostiles there need force, file ONE request to"
        .. " military command - what you need, where, and why. If they do not, file none."
end
GR["gov.record"] = function(T)
    local f = T.f
    if not (f.record and f.record ~= "") then return nil end
    return "\nYOUR RECORD AS GOVERNOR (engine-counted): " .. f.record .. "."
end
GR["gov.roster"] = function(T) return AI_Influence.GovRosterBlock(T.f.roster) end
-- #912 C5c-1 what he reported before and the answers his requests got (AI_Influence.GovMemoryBlock; nil = nothing to say / OFF)
GR["gov.memory"] = function(T)
    local s = AI_Influence.GovMemoryBlock and AI_Influence.GovMemoryBlock(tostring(T.f.govid or ""), T.f._govMemory) or ""
    if s == "" then return nil end
    return s
end
GR["gov.outcomes"] = function(T)
    local s = AI_Influence.OutcomeBlock(T.f.outc, nil, true)   -- build 1035 (#187): it answers in orders
    if s == "" then return nil end
    return s
end
GR["gov.books"] = function(T)   -- #891 N1 his station's books, one line (no second review)
    local s = (AI_Influence.StnGovBooksLine and AI_Influence.StnGovBooksLine(T.f.govid)) or ""
    if s == "" then return nil end
    return s
end
-- GEMINI SPEC-TRADE-PROFIT-1: nil when empty/OFF so gov_baseline.json parity stays byte-for-byte unchanged
GR["gov.profit"] = function(T)
    return (AI_Influence.ProfitGovernorBlock and AI_Influence.ProfitGovernorBlock(T.f and T.f.sectors)) or nil
end
GR["gov.stations"] = function(T)   -- CODEX GOV-STEWARD-1 S1: an unread/OFF picture is skipped, not marked included.
    local text = AI_Influence.GovStationWords(T.f._govStations)
    if T.f._stationReportDue then
        if text == "" then text = "\nThe complete reading found no owned station in your governed sectors." end
        if AI_Influence.GovActMode and AI_Influence.GovActMode() >= 1 then
            text = text .. ' A station report is due: fix station problems you have authority for via "station_actions"'
                .. " and write in \"report\" what you actually did or what awaits the commander's decision."
        else
            text = text .. " A station report is due: put the observations and any request for the commander in report, in your own words."
                .. " This is knowledge only: no station repair, funding or reassignment has been carried out by this review. Do not claim that one has."
        end
    end
    if text ~= "" then return text end
end
GR["gov.rules"] = function(T)
    if tostring(T.f.stationonly or "") == "1" then
        if AI_Influence.GovActMode and AI_Influence.GovActMode() >= 1 then
            return "\n\nThis review concerns your stations only. You command no ship through this review: leave orders empty and request empty."
                .. ' Solve station problems you have authority for with "station_actions", use "propose_build" for capital construction,'
                .. ' and state in "report" only what was actually done or awaits confirmation.'
        end
        return "\n\nThis review concerns your stations only. You command no ship through this review: leave orders empty and request empty."
            .. " Tell the commander what the readings show and what needs his attention. Do not claim any work or payment has happened."
    end
    local sectors = tostring(T.f.sectors or "")
    return "\n\nRULES: Task ONLY the CIVILIAN ships on your list, by their ID (like ABC-123), one order each, at most " .. (AI_Influence.GOV_MAX_PER_REVIEW or MAX_PER_REVIEW)
        .. " ships this review - change what needs changing, not everything. An IDLE civilian ship is wasted: give it work that"
        .. " serves the mandate. A ship that is already working keeps its job unless a threat demands otherwise. A ship marked"
        .. " PLAYER-TASKED is doing the player's own orders: leave it alone. You act ONLY in your sectors: a civilian ship of"
        .. " yours outside them, or in danger, is brought HOME with move_to. Sectors are only yours: " .. sectors .. "."
        .. " If nothing needs doing, give no orders and file no request."
end
GR["gov.verbs"] = function(T)
    if tostring(T.f.stationonly or "") == "1" then return nil end
    return "\n\nVERBS (civilian ships only): move_to (the ship comes in to YOUR station, the safe harbour), hold,"
        .. " automine (a miner mines on its own), autotrade (a trader trades on its own)."
end
-- GEMINI #194 SPEC-GOVERNOR-PROSPECT-1: nil when OFF or no eligible miner/active run -> 0 parity impact on gov_baseline.json
GR["gov.prospect"] = function(T)
    local f = type(T) == "table" and T.f or nil
    if type(f) ~= "table" or tostring(f.stationonly or "") == "1" or tostring(f.reqonly or "") == "1" then return nil end
    if not (AI_Influence.GovProspectEnabled and AI_Influence.GovProspectEnabled()) then return nil end
    local ships = AI_Influence.GovRosterParse(f.roster)
    local ov = AI_Influence.GovOverruledMap(f.overruled)
    local elig = {}
    for _, s in ipairs(ships) do
        if not AI_Influence.GovIsMilitary(s) and s.role == "miner" and not s.playerTasked and s.order ~= "Prospect"
            and not (ov[s.id] and ov[s.id]["prospect"])
            and s.skill and s.skill >= 60 and s.probes and s.probes >= 1 then
            elig[#elig + 1] = s.id .. " (" .. tostring(s.probes) .. " probes, skill " .. tostring(s.skill) .. ")"
        end
    end
    local gid = tostring(f.govid or "")
    local activeWire = tostring(f.practive or "")
    local live = (gid ~= "" and AI_Influence._govProspect) and AI_Influence._govProspect[gid] or nil
    local liveList = {}
    for sid, rec in pairs(type(live) == "table" and live or {}) do
        if type(rec) == "table" and (rec.state == "dispatched" or rec.state == "running") then
            liveList[#liveList + 1] = sid .. " in " .. tostring(rec.sec or "?") .. " (" .. tostring(rec.state) .. ")"
        end
    end
    table.sort(liveList)
    if #elig == 0 and activeWire == "" and #liveList == 0 then return nil end
    local parts = {}
    if #elig > 0 then
        local wareNote = (tostring(f.prwares or "") ~= "") and (" for station resources (" .. tostring(f.prwares) .. ")") or ""
        parts[#parts + 1] = "PROSPECTING (bounded 45 min cap): eligible miners aboard with probes and skill >= 60: "
            .. table.concat(elig, ", ") .. wareNote .. ". When governed sectors lack resource probes or need mineral/gas yields scouted, "
            .. 'use {"verb":"prospect","who":"<miner ID>","sector":"<one of your sectors>"}.'
    end
    local actTxt = (activeWire ~= "") and activeWire or table.concat(liveList, "; ")
    if actTxt ~= "" then
        parts[#parts + 1] = "ACTIVE PROSPECTING: " .. actTxt .. "."
    end
    parts[#parts + 1] = "PROSPECTING SAY=DO: State only that you dispatched a ship to prospect; never claim resources or yields were found until a finished prospecting report arrives."
    return "\n" .. table.concat(parts, " ")
end
-- GEMINI SPEC-GOV-ACT-1 (#209): action-first station care (nil when REPORT ONLY or no stations -> 0 parity impact)
GR["gov.station_care"] = function(T)
    if not (AI_Influence.GovActMode and AI_Influence.GovActMode() >= 1) then return nil end
    local pic = T.f and T.f._govStations
    if type(pic) ~= "table" or pic.available ~= true or (tonumber(pic.total) or 0) == 0 then return nil end
    if AI_Influence.GovStationCarePrompt then
        return AI_Influence.GovStationCarePrompt(T.f, pic)
    end
    return nil
end
GR["gov.output"] = function(T)
    return "\n\nReply ONLY with JSON, no prose:"
        .. '\n{"say":"<one short line: what you are doing and why>","orders":[{"verb":"...","who":"<ship ID>",'
        .. '"sector":"<one of your sectors>"}],'
        .. '"request":"<ONLY if force is needed: one or two sentences to military command - what, where, why; else empty>",'
        .. '"report":"<1-3 sentences to the player if something deserves his attention, else empty>"}'
end
-- id, section (contract 4.5), authority (contract 4.3)
local GOV_PIECES = {
    { "gov.identity", "B", "ledger" }, { "gov.mandate", "D", "ledger" }, { "gov.role", "D", "rules" },
    { "gov.urgent", "C", "engine" }, { "gov.situation", "C", "engine" }, { "gov.sectorroles", "C", "engine" }, { "gov.workforce", "C", "engine" }, { "gov.noships", "C", "engine" }, { "gov.record", "F", "history" },
    { "gov.roster", "C", "engine" }, { "gov.outcomes", "F", "history" }, { "gov.memory", "F", "history" }, { "gov.books", "C", "engine" }, { "gov.profit", "C", "engine" },
    { "gov.stations", "C", "engine" },   -- CODEX GOV-STEWARD-1 S1: bounded sector station snapshot
    { "gov.rules", "H", "rules" }, { "gov.verbs", "G", "rules" }, { "gov.prospect", "G", "rules" }, { "gov.station_care", "G", "rules" }, { "gov.output", "I", "rules" },
}
-- the pieces join the registry the first time a review is compiled (the registry is loaded after this file)
local function govRegister()
    if not AI_Influence.RegisterProvider then return false end
    for _, d in ipairs(GOV_PIECES) do
        if not (AI_Influence.PROVIDERS and AI_Influence.PROVIDERS[d[1]]) then   -- CODEX GOV-STEWARD-1: late missing piece, no duplicate registrations.
        local ok, err = AI_Influence.RegisterProvider({ id = d[1], mode = "governor", section = d[2], authority = d[3],
            owner = "aic_governor GovPrompt", sig = false, why = "a piece of the governor's review, verbatim", render = GR[d[1]] })
        if not ok then log("GOVERNOR REGISTRY " .. tostring(err)) end
        end
    end
    return AI_Influence.PROVIDERS ~= nil and AI_Influence.PROVIDERS["gov.identity"] ~= nil
        and AI_Influence.PROVIDERS["gov.stations"] ~= nil
        and AI_Influence.PROVIDERS["gov.prospect"] ~= nil
        and AI_Influence.PROVIDERS["gov.station_care"] ~= nil   -- CODEX GOV-STEWARD-1: registration failure takes the supported direct fallback.
end
AI_Influence.GovRegister = govRegister
AI_Influence.PLANS = AI_Influence.PLANS or {}
AI_Influence.PLANS.governor = {}
for _, d in ipairs(GOV_PIECES) do AI_Influence.PLANS.governor[#AI_Influence.PLANS.governor + 1] = { r = d[1] } end
AI_Influence.PLANS.governor[#AI_Influence.PLANS.governor + 1] = { m = "the request", fn = function(T, sys) return { { role = "system", content = sys } } end }
-- the same pieces in the same order, for a runtime without aic_compiler.lua (a gate's own runtime, or the compiler failed in
-- game): the review is never stopped by the compiler - the same words, no briefing record, said in the log
function AI_Influence.GovPromptDirect(T)
    local sys = ""
    for _, d in ipairs(GOV_PIECES) do
        local x = GR[d[1]](T)
        if x then sys = sys .. x end
    end
    return sys
end

-- ============================================================================================================================
-- #912 C5c-1 GOVERNORS REMEMBER (Ken 2026-10-29, ledger C5c-Q1: REPORTS AND ANSWERS by default; ANSWERS ONLY / REPORTS ONLY / OFF).
-- REPORTS: up to 3 complete facts naming his station/sectors, read from his card before the current review (900 bytes total).
-- ANSWERS: the chain's
-- decisions on his security requests, read from the requests themselves (aic_milreq.lua) - one still pending is said to be
-- pending, so he does not file it again. SETTING ECONOMIC > GOVERNORS "Governors remember" (GOV_MEMORY 3 / 2 / 1 / 0).
AI_Influence.GOV_MEMORY = AI_Influence.GOV_MEMORY or 3
AI_Influence._govMem = AI_Influence._govMem or {}
local function gnow()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end
local function ago(s)
    s = math.max(0, math.floor(tonumber(s) or 0))
    if s < 3600 then return math.max(1, math.floor(s / 60)) .. " min ago" end
    if s < 172800 then return math.floor(s / 3600) .. " h ago" end
    return math.floor(s / 86400) .. " days ago"
end
-- Existing BY NAMES policy, maximum three complete source records/900 bytes. Never clip away a qualification.
function AI_Influence.GovMemoryPick(card, names, omitted)
    local facts = (type(card) == "table" and type(card.facts) == "table") and card.facts or {}
    local low = {}
    for _, n in ipairs(type(names) == "table" and names or {}) do
        n = tostring(n or ""):lower()
        if #n >= 3 then low[#low + 1] = n end
    end
    local out, bytes = {}, 0
    for i = #facts, 1, -1 do
        local t = tostring(type(facts[i]) == "table" and facts[i].t or "")
        for _, n in ipairs(low) do
            if t:lower():find(n, 1, true) then
                if bytes + #t <= 900 then
                    out[#out + 1] = t
                    bytes = bytes + #t
                elseif type(omitted) == "table" then
                    omitted[#omitted + 1] = "fact " .. i .. " omitted whole: " .. #t .. " bytes exceeds remaining " .. (900 - bytes)
                end
                break
            end
        end
        if #out >= 3 then break end
    end
    return out
end
-- Only explicit records made by this governor's report producer belong beneath "your own words".
-- Old explicit reports may lack metadata; contradictory source/category never gets promoted by its wording alone.
function AI_Influence.GovOwnReportCard(card)
    local out, excluded = {}, 0
    local prefix = "As governor I reported to the player: "
    for _, f in ipairs(type(card) == "table" and type(card.facts) == "table" and card.facts or {}) do
        if type(f) == "table" and type(f.t) == "string" and f.t:sub(1, #prefix) == prefix
            and (f.p == nil or f.p == "npc_claim") and (f.c == nil or f.c == "report") then
            out[#out + 1] = f   -- original whole text/metadata, not a rewritten summary
        else excluded = excluded + 1 end
    end
    return { facts = out }, excluded
end
-- Current review waits for its named card. Callback callers receive turn-local evidence, never a different incumbent's cache.
function AI_Influence.GovMemoryRefresh(gid, seed, names, done)
    seed = tostring(seed or "")
    local mode = tonumber(AI_Influence.GOV_MEMORY) or 0
    local settled = false
    local function finish(card, why)
        if settled then return end
        settled = true
        local omitted = {}
        local reports, excluded = AI_Influence.GovOwnReportCard(card)
        local memory = { reports = AI_Influence.GovMemoryPick(reports, names, omitted), t = gnow() }
        if excluded > 0 then log("GOVMEM " .. tostring(gid) .. " excluded " .. excluded .. " non-report record(s) from own reports") end
        if done then done(memory)
        else AI_Influence._govMem[tostring(gid)] = memory end
        for _, reason in ipairs(omitted) do log("GOVMEM " .. tostring(gid) .. " " .. reason) end
        log("GOVMEM " .. tostring(gid) .. " current card: " .. #memory.reports .. " complete record(s)" .. (why and ("; " .. why) or ""))
    end
    if (mode ~= 1 and mode ~= 3) or seed == "" or seed == "nil" or not AI_Influence.LoadCard then
        return finish(nil, "reports off or card unavailable")
    end
    local ok, err = pcall(AI_Influence.LoadCard, "npc" .. seed:gsub("%-", "m"), function(card) finish(card) end)
    if not ok then finish(nil, "card read failed") end
end
-- pure (on _corps.req): the answers his requests got -> lines, newest first (<= 2), a pending one said as pending
function AI_Influence.GovAnswers(gid, st, now)
    gid = tostring(gid or "")
    st = st or AI_Influence._corps
    now = tonumber(now) or gnow()
    local rows = {}
    for top, q in pairs((type(st) == "table" and type(st.req) == "table") and st.req or {}) do
        for _, r in ipairs(type(q) == "table" and q or {}) do
            if type(r) == "table" and tostring(r.gid or "") == gid then rows[#rows + 1] = { r = r, top = top } end
        end
    end
    table.sort(rows, function(a, b) return (tonumber(a.r.t) or 0) > (tonumber(b.r.t) or 0) end)
    local out = {}
    for _, x in ipairs(rows) do
        if #out >= 2 then break end
        local r = x.r
        local bid = type(st.by) == "table" and st.by[x.top] or nil
        local occ = bid and type(st.seat) == "table" and st.seat[bid] or nil
        local who = tostring(r.by or (occ and occ.n) or "military command")
        local why = (r.why and tostring(r.why) ~= "") and (": " .. (tostring(r.why):gsub("%s+", " ")):sub(1, 120)) or ""
        if r.state == "pending" then
            out[#out + 1] = "your request (" .. ago(now - (tonumber(r.t) or now)) .. ") is still before " .. who .. " - do not file it again"
        elseif r.state == "deferred" then
            out[#out + 1] = "DEFERRED by " .. who .. " (" .. ago(now - (tonumber(r.dt) or tonumber(r.t) or now)) .. ")" .. why
        elseif r.state == "accepted" then
            out[#out + 1] = "ACCEPTED by " .. who .. ((r.exec and r.exec ~= r.by) and (" - " .. tostring(r.exec) .. " carries it out") or "") .. why
        elseif r.state == "declined" then
            out[#out + 1] = "DECLINED by " .. who .. why
        end
    end
    return out
end
-- the piece's text ("" = nothing to say, or OFF)
function AI_Influence.GovMemoryBlock(gid, memory)
    local mode = tonumber(AI_Influence.GOV_MEMORY) or 0
    if mode <= 0 or gid == "" then return "" end
    local s = ""
    local m = type(memory) == "table" and memory or AI_Influence._govMem[tostring(gid)]
    if (mode == 3 or mode == 1) and type(m) == "table" and type(m.reports) == "table" and #m.reports > 0 then
        s = s .. "\nWHAT YOU REPORTED BEFORE (your own words, at earlier reviews):\n- " .. table.concat(m.reports, "\n- ")
    end
    if mode == 3 or mode == 2 then
        local a = AI_Influence.GovAnswers(gid)
        if #a > 0 then s = s .. "\nTHE ANSWERS YOU GOT (military command, on your security requests):\n- " .. table.concat(a, "\n- ") end
    end
    return s
end

function AI_Influence.GovPrompt(f, stationPic)
    -- CODEX GOV-STEWARD-1 S1: one picture for either compiler or direct fallback, never two reads of a changing world.
    if stationPic ~= nil then f._govStations = stationPic
    else f._govStations = AI_Influence.GovStationRead(f.govid, f.sectors) or false end
    -- #912 M3 the governor's review is COMPILED (AI_Influence.PLANS.governor, above): the same words in the same order
    local T = { f = f, token = tostring(f.govid or ""), ctx = { role = "governor", real_facid = "player" } }
    if not (AI_Influence.CompileDecisionEnvironment and govRegister()) then
        log("GOVERNOR built without the compiler (aic_compiler.lua not loaded) - the same words, no briefing record")
        return AI_Influence.GovPromptDirect(T)
    end
    local env = AI_Influence.CompileDecisionEnvironment({ mode = "governor", T = T })
    return (env and env.system) or ""
end

-- FULL tracing can export the exact briefing already sent to a governor. Reuse /raw's byte-safe
-- transport and decoder; OFF/SUMMARY, the prompt itself and model admission are unchanged.
local govDumpSequence = 0
function AI_Influence.GovPromptDump(gid, sys)
    if (tonumber((AI_Influence.COMPILER or {}).trace) or 0) < 2 then return nil end
    if type(AI_Influence.RawDumpLines) ~= "function" or type(sys) ~= "string" or sys == "" then return nil end
    govDumpSequence = govDumpSequence + 1
    local stamp = "gov_" .. tostring(gid or ""):gsub("[^%w%-_]", "_") .. "_"
        .. tostring(math.floor(gnow() * 1000)) .. "_" .. tostring(govDumpSequence)
    local lines = AI_Influence.RawDumpLines({ { role = "system", content = sys } }, stamp)
    for _, line in ipairs(lines) do log(line) end
    log("RAWDUMP " .. stamp .. " END messages=1 chars=" .. #sys .. " lines=" .. #lines)
    return stamp
end

-- ---------------------------------------------------------------- live

AI_Influence._govBusy = AI_Influence._govBusy or {}
AI_Influence._govShip = AI_Influence._govShip or {}   -- ship idcode -> governing station idcode (for receipts)
AI_Influence._govOutc = AI_Influence._govOutc or {}   -- station idcode -> recent receipt lines
AI_Influence._govLast = AI_Influence._govLast or {}   -- station idcode -> { say, n, t } for the tracker
AI_Influence._govReported = AI_Influence._govReported or {}
AI_Influence._govRequested = AI_Influence._govRequested or {}   -- #670 station idcode -> { t, key }

local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end

local function parse(params)
    local p = {}
    params = tostring(params or "")
    -- `mandate` rides LAST and is the player's free text: the rest of the line, so a '|' cannot cut fields
    local mi = string.find(params, "|mandate=", 1, true)
    if mi then
        p.mandate = string.sub(params, mi + 9)
        params = string.sub(params, 1, mi - 1)
    end
    for pair in string.gmatch(params, "([^|]+)") do
        local eq = string.find(pair, "=")
        if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
    end
    return p
end

-- GOV-LOG-1: capped persistent store (newest 40, chronological 1..N) of real governor acts with engine receipts.
local GOVLOG_TOKEN = "aic_gov_log"
local GOVLOG_MAX = 40
AI_Influence._govLog = AI_Influence._govLog or { entries = {}, seen = {}, loaded = false, hydrating = false }
AI_Influence._govReviewBatch = AI_Influence._govReviewBatch or {}
AI_Influence._govShipBatch = AI_Influence._govShipBatch or {}
AI_Influence._govBatchSeq = AI_Influence._govBatchSeq or 0

function AI_Influence.GovLogEnabled()
    if AI_Influence.GOVERNORS_ENABLED == false or AI_Influence.GOV_LOG_ON == false then return false end
    if type(AI_Influence.MD_TUNE) == "table" and tonumber(AI_Influence.MD_TUNE.govmin) == 0 then return false end
    if type(AI_Influence.TuneGet) == "function" then
        local ok, v = pcall(AI_Influence.TuneGet, "o_tcGovernors")
        if ok and v == 0 then return false end
    end
    return true
end

local function cleanGovLogText(s)
    s = tostring(s or ""):gsub("[\r\n|]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if AI_Influence.CleanText then
        local ok, c = pcall(AI_Influence.CleanText, s)
        if ok and type(c) == "string" and c ~= "" then s = c end
    end
    return s:sub(1, 220)
end

-- #212 FIX #2: scrub legacy "Governor null" / "Governor Governor" phrases at read time without rewriting stored cards.
function AI_Influence.GovScrubLogText(s)
    local clean = cleanGovLogText(s)
    if clean == "" then return "" end
    local out = " " .. clean .. " "
    for _ = 1, 4 do
        local nxt = out
        nxt = nxt:gsub("([^%w_][Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr])%s+[Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr]([^%w_])", "%1%2")
        nxt = nxt:gsub("([^%w_][Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr])%s+[Nn][Uu][Ll][Ll]([^%w_])", "%1%2")
        nxt = nxt:gsub("([^%w_][Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr])%s+[Nn][Ii][Ll]([^%w_])", "%1%2")
        nxt = nxt:gsub("([^%w_][Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr])%s+[Nn][Oo][Nn][Ee]([^%w_])", "%1%2")
        nxt = nxt:gsub("([^%w_][Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr])%s+[Uu][Nn][Kk][Nn][Oo][Ww][Nn]([^%w_])", "%1%2")
        nxt = nxt:gsub("([^%w_][Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr])%s+%?([^%w_])", "%1%2")
        if nxt == out then break end
        out = nxt
    end
    return out:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function saveGovLogRaw()
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return false end
    local st = AI_Influence._govLog
    if not st.loaded or (AI_Influence.LoadCard ~= nil and st.hydratedWith ~= AI_Influence.LoadCard) then return false end
    local card = AI_Influence.NewCard()
    card.v = 1
    card.entries = {}
    for i = 1, #st.entries do
        local e = st.entries[i]
        if type(e) == "table" and type(e.text) == "string" and e.text ~= "" then
            card.entries[#card.entries + 1] = { t = tonumber(e.t) or 0, text = e.text, key = e.key }
        end
    end
    AI_Influence.StoreCard(GOVLOG_TOKEN, card)
    return true
end

function AI_Influence.GovLogHydrate()
    local st = AI_Influence._govLog
    if st.hydrating then return end
    local loader = AI_Influence.LoadCard
    if not loader then
        st.loaded = true
        st.hydratedWith = nil
        return
    end
    st.hydrating = true
    loader(GOVLOG_TOKEN, function(card)
        st.hydrating = false
        local merged, seen = {}, {}
        if type(card) == "table" and type(card.entries) == "table" then
            for _, r in ipairs(card.entries) do
                if type(r) == "table" and type(r.text) == "string" and r.text ~= "" then
                    local k = (type(r.key) == "string" and r.key ~= "") and r.key or nil
                    if not (k and seen[k]) then
                        if k then seen[k] = true end
                        merged[#merged + 1] = { t = math.floor(tonumber(r.t) or 0), text = cleanGovLogText(r.text), key = k }
                    end
                end
            end
        end
        local addedPre = false
        for _, r in ipairs(st.entries or {}) do
            if type(r) == "table" and type(r.text) == "string" and r.text ~= "" then
                local k = (type(r.key) == "string" and r.key ~= "") and r.key or nil
                if not (k and seen[k]) then
                    if k then seen[k] = true end
                    merged[#merged + 1] = { t = math.floor(tonumber(r.t) or 0), text = cleanGovLogText(r.text), key = k }
                    addedPre = true
                end
            end
        end
        while #merged > GOVLOG_MAX do
            local old = table.remove(merged, 1)
            if old and old.key then seen[old.key] = nil end
        end
        st.entries = merged
        st.seen = seen
        st.loaded = true
        st.hydratedWith = loader
        if addedPre then saveGovLogRaw() end
    end)
end

function AI_Influence.GovLogAvailable()
    local st = AI_Influence._govLog
    if not st.loaded and not AI_Influence.LoadCard then st.loaded = true end
    return st.loaded == true
end

function AI_Influence.GovLogEntries()
    if not AI_Influence.GovLogEnabled() then return {} end
    local st = AI_Influence._govLog
    local out = {}
    for i = 1, #st.entries do
        local e = st.entries[i]
        if type(e) == "table" and type(e.text) == "string" and e.text ~= "" then
            out[#out + 1] = { t = tonumber(e.t) or 0, text = AI_Influence.GovScrubLogText(e.text) }
        end
    end
    return out
end

function AI_Influence.GovLogRecord(text, receiptKey, at)
    if not AI_Influence.GovLogEnabled() then return false end
    if type(receiptKey) ~= "string" or receiptKey == "" then return false end
    local clean = cleanGovLogText(text)
    if clean == "" then return false end
    local st = AI_Influence._govLog
    st.entries = st.entries or {}
    st.seen = st.seen or {}
    if st.seen[receiptKey] then return false end
    st.seen[receiptKey] = true
    local ts = math.floor(tonumber(at) or now())
    st.entries[#st.entries + 1] = { t = ts, text = clean, key = receiptKey }
    while #st.entries > GOVLOG_MAX do
        local old = table.remove(st.entries, 1)
        if old and old.key then st.seen[old.key] = nil end
    end
    saveGovLogRaw()
    return true
end

local GOV_NULLISH = { [""] = true, ["null"] = true, ["nil"] = true, ["none"] = true, ["unknown"] = true, ["?"] = true, ["governor"] = true }
function AI_Influence.GovCleanName(raw)
    local s = cleanGovLogText(raw or "")
    local tail = s:match("^[Gg][Oo][Vv][Ee][Rr][Nn][Oo][Rr]%s+(.+)$")
    if tail then
        local tl = cleanGovLogText(tail):lower()
        if GOV_NULLISH[tl] then return "" end
        return s
    end
    if GOV_NULLISH[s:lower()] then return "" end
    return s
end

function AI_Influence.GovTitle(raw)
    local nm = AI_Influence.GovCleanName(raw)
    if nm == "" then return "Governor" end
    if nm:lower():match("^governor%s+") then return nm end
    return "Governor " .. nm
end

function AI_Influence.GovSender(raw)
    local nm = AI_Influence.GovCleanName(raw)
    if nm == "" then return "Governor" end
    return nm
end

function AI_Influence._govRecordLapse(gidRaw, atRaw, whyRaw, seedRaw, stationRaw, sectorsRaw)
    local seed = tostring(seedRaw or "")
    if seed ~= "" and AI_Influence._govBySeed then
        AI_Influence._govBySeed[seed] = nil
    end
    local station = AI_Influence.GovCleanName(stationRaw or "")
    local sectors = cleanGovLogText(sectorsRaw or "")
    local why = tostring(whyRaw or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local where = sectors ~= "" and sectors or (station ~= "" and station or "governed territory")
    local stLbl = station ~= "" and station or "the station"
    local msg
    if why == "station_lost" then
        msg = "The governorship of " .. where .. " lapsed when " .. stLbl .. " fell."
    elseif why == "station_transferred" then
        msg = "The governorship of " .. where .. " lapsed when " .. stLbl .. " left your control."
    elseif why == "manager_lost" then
        msg = "The governorship of " .. where .. " lapsed when " .. stLbl .. " lost its manager."
    else
        msg = "The governorship of " .. where .. " lapsed."
    end
    local gidKey = cleanGovLogText(gidRaw or ""):gsub("^%$g", "")
    if gidKey == "" then gidKey = (station ~= "" and station or where) end
    local atNum = tonumber(atRaw)
    local ts = (atNum and atNum == atNum and atNum >= 0) and math.floor(atNum) or math.floor(now())
    local key = "lapsed:" .. gidKey .. ":" .. tostring(ts)
    local st = AI_Influence._govLog
    if type(st) == "table" and type(st.entries) == "table" then
        if st.seen and st.seen[key] then return false end
        local legacyPrefix = "lapse:" .. gidKey .. ":" .. why .. ":"
        for i = 1, #st.entries do
            local ek = type(st.entries[i]) == "table" and st.entries[i].key or nil
            if type(ek) == "string" and ek:sub(1, #legacyPrefix) == legacyPrefix then
                local oldTs = tonumber(ek:sub(#legacyPrefix + 1)) or tonumber(st.entries[i].t) or ts
                if math.abs(oldTs - ts) <= 5 then
                    if st.seen then st.seen[key] = true end
                    return false
                end
            end
        end
    end
    return AI_Influence.GovLogRecord(msg, key, ts)
end

function AI_Influence.GovLogOnEvent(params)
    local p = parse(params)
    local kind = tostring(p.kind or "")
    local who = AI_Influence.GovCleanName(p.who or "")
    local govTitle = AI_Influence.GovTitle(who)
    local station = AI_Influence.GovCleanName(p.station or "")
    local sectors = cleanGovLogText(p.sectors or "")
    local seed = tostring(p.seed or "")
    if kind == "appointed" or kind == "granted" or kind == "revoked" then
        if who == "" then return false end
        if seed ~= "" then
            AI_Influence._govBySeed = AI_Influence._govBySeed or {}
            local cur = AI_Influence._govBySeed[seed] or {}
            cur.gov = who
            if station ~= "" then cur.station = station end
            if sectors ~= "" then cur.sectors = AI_Influence.GovSectorList(sectors) end
            AI_Influence._govBySeed[seed] = cur
        end
    elseif (kind == "dismissed" or kind == "lapsed") and seed ~= "" and AI_Influence._govBySeed then
        AI_Influence._govBySeed[seed] = nil
    end
    local ts = math.floor(now())
    if kind == "appointed" then
        local where = sectors ~= "" and sectors or (station ~= "" and station or "your territory")
        local stNote = (station ~= "" and station ~= where) and (" (" .. station .. ")") or ""
        return AI_Influence.GovLogRecord(govTitle .. " appointed over " .. where .. stNote .. ".",
            "appoint:" .. seed .. ":" .. station .. ":" .. where .. ":" .. tostring(ts), ts)
    elseif kind == "dismissed" then
        if who == "" and station == "" then return false end
        local stNote = station ~= "" and (" at " .. station) or ""
        return AI_Influence.GovLogRecord(govTitle .. " removed from office" .. stNote .. ".",
            "dismiss:" .. seed .. ":" .. station .. ":" .. tostring(ts), ts)
    elseif kind == "lapsed" then
        return AI_Influence._govRecordLapse(p.gid, p.at, p.why, seed, p.station, p.sectors)
    end
    return false
end

-- Forward-declared so GovFlushBatchReport / GovNoteOutcome call the exact same closure.
local report

local function cleanGovReason(raw)
    local s = tostring(raw or ""):gsub("[\r\n|]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("^AIC%s+[%u_]+%s*%-%s*", "")
    s = s:gsub("^.-%u%u%u%-%d%d%d:%s*", "")
    local firstSent = s:match("^([^%.%!%?]+[%.%!%?])")
    if firstSent and #firstSent >= 12 and #firstSent <= 140 then
        s = firstSent
    elseif #s > 140 then
        s = s:sub(1, 137):gsub("%s+[^%s]*$", "") .. "..."
    end
    return s:gsub("^%s+", ""):gsub("%s+$", "")
end

local function govVerbLabel(verb)
    verb = tostring(verb or "")
    if verb == "move_to" then return "move to"
    elseif verb == "automine" then return "mine"
    elseif verb == "autotrade" then return "trade"
    elseif verb == "hold" then return "hold position"
    elseif verb == "prospect" then return "prospect"
    end
    return verb:gsub("_", " ")
end

local function splitGovSentences(txt)
    local out = {}
    local s = tostring(txt or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local n, i, start = #s, 1, 1
    while i <= n do
        local ch = s:sub(i, i)
        if ch == "\n" or ch == "!" or ch == "?" or ch == "." then
            local isDot = (ch == ".")
            local prevD = (i > 1) and s:sub(i - 1, i - 1):match("%d")
            local nextD = (i < n) and s:sub(i + 1, i + 1):match("%d")
            if isDot and prevD and nextD then
                i = i + 1
            else
                local j = i
                while j < n and s:sub(j + 1, j + 1):match("[%.%!%?]") do j = j + 1 end
                local piece = s:sub(start, j):match("^%s*(.-)%s*$")
                if piece and piece ~= "" then out[#out + 1] = piece end
                i = j + 1
                start = i
            end
        else
            i = i + 1
        end
    end
    if start <= n then
        local tail = s:sub(start, n):match("^%s*(.-)%s*$")
        if tail and tail ~= "" then out[#out + 1] = tail end
    end
    return out
end

local function hasGovOrderClaim(lo)
    local pats = {
        "%f[%a]ordered%f[%A]",
        "%f[%a]re%-?tasked%f[%A]",
        "%f[%a]dispatched%f[%A]",
        "%f[%a]dispatching%f[%A]",
        "%f[%a]recalled%f[%A]",
        "%f[%a]recalling%f[%A]",
        "%f[%a]redirected%f[%A]",
        "%f[%a]instructed%f[%A]",
        "%f[%a]commanded%f[%A]",
        "%f[%a]tasked%f[%A]",
        "%f[%a]told%s+.+%s+to%f[%A]",
        "%f[%a]sent%s+.+%s+back",
        "%f[%a]sent%s+.+%s+to%f[%A]",
        "%f[%a]sent%s+.+%s+home",
        "%f[%a]pulled%s+.+%s+back",
        "%f[%a]pulling%s+.+%s+back",
        "%f[%a]brought%s+.+%s+back",
        "%f[%a]bringing%s+.+%s+back",
        "%f[%a]moved%f[%A]",
        "%f[%a]moving%s+.+%s+back",
        "%f[%a]returning%s+.+%s+to",
        "holding%s+position",
        "%f[%a]is%s+holding%f[%A]",
    }
    for _, p in ipairs(pats) do
        if lo:find(p) then return true end
    end
    return false
end

local function hasGovNegativeClaim(lo)
    local pats = {
        "withheld", "not issued", "could not", "couldn't", "unable to",
        "refused", "skipped", "did not order", "failed to", "unconfirmed",
    }
    for _, p in ipairs(pats) do
        if lo:find(p, 1, true) then return true end
    end
    return false
end

local GOV_FIRST_PERSON_VERBS = {
    asked = true, requested = true, filed = true, notified = true,
    reported = true, kept = true, held = true, left = true, remained = true,
}

local function rescueCompoundClause(sent, withheldIdLower)
    local seps = { ",%s+and%s+", "%s+and%s+", ";%s*" }
    for _, sep in ipairs(seps) do
        local a, b = sent:match("^(.-)" .. sep .. "(.+)$")
        if a and b then
            local la, lb = a:lower(), b:lower()
            local ca = hasGovOrderClaim(la) and (not withheldIdLower or la:find(withheldIdLower, 1, true) ~= nil)
            local cb = hasGovOrderClaim(lb) and (not withheldIdLower or lb:find(withheldIdLower, 1, true) ~= nil)
            if ca and not cb then
                local clean = b:gsub("^%s+", "")
                local fw = clean:match("^(%a+)%f[%A]")
                if fw and GOV_FIRST_PERSON_VERBS[fw] then
                    clean = "I " .. clean
                else
                    clean = clean:gsub("^(%a)", string.upper)
                end
                if not clean:match("[%.%!%?]$") then clean = clean .. "." end
                return clean
            elseif cb and not ca then
                local clean = a:gsub("%s*[,;]%s*$", ""):gsub("^%s+", "")
                clean = clean:gsub("^(%a)", string.upper)
                if not clean:match("[%.%!%?]$") then clean = clean .. "." end
                return clean
            end
        end
    end
    return nil
end

function AI_Influence.GovReconcileOutcomeReport(text, batch, ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local orig = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local ships = type(batch) == "table" and batch.ships or {}
    local accepted, withheld = {}, {}
    local ids = {}
    for sid in pairs(ships) do ids[#ids + 1] = sid end
    table.sort(ids)
    for _, sid in ipairs(ids) do
        local info = ships[sid]
        if info and info.accepted then
            accepted[#accepted + 1] = { id = sid, verb = info.verb or "", sector = info.sector or "" }
        elseif info then
            withheld[#withheld + 1] = {
                id = sid,
                verb = info.verb or "",
                status = info.status or "REFUSED",
                reason = cleanGovReason(info.reason or ""),
            }
        end
    end
    if #withheld == 0 then
        if orig == "" and #accepted > 0 then
            local fallback = tostring(ctx.say or "I have re-tasked ships under my governorship.")
                .. " (" .. #accepted .. " ship" .. (#accepted == 1 and "" or "s") .. " re-tasked.)"
            return fallback, true
        end
        return orig, false
    end

    local withheldLines = {}
    for _, w in ipairs(withheld) do
        local vl = govVerbLabel(w.verb)
        local why = w.reason ~= "" and (": " .. w.reason) or "."
        if not why:match("[%.%!%?]$") then why = why .. "." end
        withheldLines[#withheldLines + 1] = "Order to " .. w.id .. " (" .. vl .. ") was not issued" .. why
    end
    local withheldSummary = table.concat(withheldLines, " ")

    local kept, changed = {}, false
    for _, sent in ipairs(splitGovSentences(orig)) do
        local lo = sent:lower()
        if hasGovNegativeClaim(lo) then
            kept[#kept + 1] = sent
        elseif #accepted == 0 then
            if hasGovOrderClaim(lo) then
                changed = true
                local rescued = rescueCompoundClause(sent, nil)
                if rescued and rescued ~= "" then kept[#kept + 1] = rescued end
            else
                kept[#kept + 1] = sent
            end
        else
            local badId = nil
            for _, w in ipairs(withheld) do
                local wid = tostring(w.id or ""):lower()
                if wid ~= "" and lo:find(wid, 1, true) and hasGovOrderClaim(lo) then
                    badId = wid
                    break
                end
            end
            if badId then
                changed = true
                local rescued = rescueCompoundClause(sent, badId)
                if rescued and rescued ~= "" then kept[#kept + 1] = rescued end
            else
                kept[#kept + 1] = sent
            end
        end
    end

    if #accepted > 0 and orig == "" then
        kept[#kept + 1] = tostring(ctx.say or "I have re-tasked ships under my governorship.")
            .. " (" .. #accepted .. " ship" .. (#accepted == 1 and "" or "s") .. " re-tasked.)"
        changed = true
    end
    if #kept == 0 and #accepted == 0 and tostring(ctx.urgent or "") ~= "" and tostring(ctx.actSummary or "") == "" then
        kept[#kept + 1] = tostring(ctx.urgent) .. "."
    end
    local base = table.concat(kept, " ")
    if base ~= "" then
        return base .. " " .. withheldSummary, true
    end
    return withheldSummary, true
end

function AI_Influence.GovFlushBatchReport(b, timedOut)
    if type(b) ~= "table" or b.reportFlushed then return false end
    b.reportFlushed = true
    if timedOut then
        for _, info in pairs(b.ships or {}) do
            if info and not info.done then
                info.done = true
                info.accepted = false
                info.status = "UNCONFIRMED"
                info.reason = "order outcome was not confirmed."
            end
        end
    end
    if AI_Influence._govReviewBatch then AI_Influence._govReviewBatch[b.id] = nil end
    if AI_Influence._govShipBatch then
        for sid in pairs(b.ships or {}) do
            if AI_Influence._govShipBatch[sid] == b.id then
                AI_Influence._govShipBatch[sid] = nil
            end
        end
    end
    local pr = b.pendingReport
    if type(pr) ~= "table" then return false end
    local reconciled, changed = AI_Influence.GovReconcileOutcomeReport(pr.rtRaw, b, pr.ctx)
    if changed then
        log("GOVREVIEW " .. tostring(pr.gid) .. " SAYDO order_outcome reconciled ("
            .. tostring(b.accepted or 0) .. "/" .. tostring(b.want or 0) .. " accepted)")
    end
    local finalActed = ((b.accepted or 0) > 0) or (pr.hasDelegate == true) or (pr.actedStation == true)
    local actSum = tostring(pr.actSummary or "")
    if pr.kind == "station" then
        local words = tostring(reconciled or ""):match("^%s*(.-)%s*$") or ""
        if actSum ~= "" then
            words = (words ~= "") and (actSum .. "\n\n" .. words) or actSum
        end
        if words == "" and (b.accepted or 0) > 0 then
            words = type(pr.say) == "string" and pr.say or ""
        end
        local sent = AI_Influence.GovStationSend(pr.f, pr.stationPic, words)
        if sent then
            AI_Influence._govPendingSitFp = AI_Influence._govPendingSitFp or {}
            AI_Influence._govPendingSitFp[pr.gid] = {
                sitFp = (pr.sitFp ~= "" and pr.sitFp or nil),
                ukey = AI_Influence.GovUrgentKey(pr.f and pr.f.urgent),
            }
        else
            log("GOVREVIEW " .. tostring(pr.gid) .. " station report not submitted; delivered state unchanged")
        end
        return sent
    end
    local hostn = tonumber(pr.f and pr.f.hostn) or 0
    if not (finalActed or pr.hasDecision or hostn > 0 or pr.urgent) then
        return false
    end
    local body = tostring(reconciled or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if actSum ~= "" then
        body = (body ~= "") and (actSum .. " " .. body) or actSum
    elseif body == "" and pr.urgent and (b.accepted or 0) == 0 then
        body = tostring(pr.f and pr.f.urgent or "") .. ". " .. tostring(pr.say or "I am holding my forces.")
    end
    return report(pr.f, pr.gid, body, { acted = finalActed, hasDecision = pr.hasDecision, sitFp = pr.sitFp })
end

function AI_Influence.GovFlushStaleBatches(tNow)
    local batches = AI_Influence._govReviewBatch
    if type(batches) ~= "table" or not next(batches) then return 0 end
    tNow = tonumber(tNow) or now()
    local stale = {}
    for _, b in pairs(batches) do
        if type(b) == "table" and not b.reportFlushed and (tNow - (tonumber(b.t) or 0)) >= 10 then
            stale[#stale + 1] = b
        end
    end
    for _, b in ipairs(stale) do
        AI_Influence.GovFlushBatchReport(b, true)
    end
    return #stale
end

-- receipts for orders a governor gave come back keyed by the SHIP; file them under his station
function AI_Influence.GovNoteOutcome(params)
    local p = parse(params)
    local cmdid = tostring(p.cmdid or "")
    local gid = AI_Influence._govShip[cmdid]
    if not gid then return end
    local q = AI_Influence._govOutc[gid] or {}
    local acceptedVerb, acceptedSec = nil, nil
    local rejStatus, rejReason = nil, nil
    for step in string.gmatch(tostring(p.lines or ""), "([^;]+)") do
        step = step:gsub("^%s+", ""):gsub("%s+$", "")
        if step ~= "" then
            q[#q + 1] = cmdid .. ": " .. step
            local idx, verb, status, rest = step:match("^step%s+(%d+)%s+([%a_]+)[^:]*:%s*([%u_]+)%f[%W](.*)$")
            if status == "ACCEPTED" and not acceptedVerb then
                acceptedVerb = verb
                acceptedSec = tostring(p["place" .. tostring(idx or "1")] or step:match(" in ([^:]+):") or "")
            elseif status and status ~= "ACCEPTED" and not rejStatus then
                rejStatus = status
                rejReason = tostring(rest or ""):gsub("^%s*%-?%s*", ""):gsub("%s+$", "")
            end
        end
    end
    while #q > 8 do table.remove(q, 1) end
    AI_Influence._govOutc[gid] = q

    local batchId = AI_Influence._govShipBatch and AI_Influence._govShipBatch[cmdid] or nil
    local b = batchId and AI_Influence._govReviewBatch and AI_Influence._govReviewBatch[batchId] or nil
    if b and b.ships and b.ships[cmdid] and not b.ships[cmdid].done then
        local info = b.ships[cmdid]
        info.done = true
        info.status = acceptedVerb and "ACCEPTED" or (rejStatus or "REFUSED")
        info.reason = acceptedVerb and "" or (rejReason or "")
        b.got = (b.got or 0) + 1
        if acceptedVerb then
            info.accepted = true
            b.accepted = (b.accepted or 0) + 1
            local v = acceptedVerb ~= "" and acceptedVerb or info.verb
            local s = (acceptedSec and acceptedSec ~= "") and acceptedSec or (info.sector ~= "" and info.sector or b.defaultSec)
            if v ~= "" then b.verbs[v] = (b.verbs[v] or 0) + 1; b.lastVerb = v end
            if s ~= "" then b.places[s] = (b.places[s] or 0) + 1; b.lastPlace = s end
        end
        if b.got >= b.want and not b.logged then
            b.logged = true
            if (b.accepted or 0) > 0 then
                local nv, np = 0, 0
                for _ in pairs(b.verbs) do nv = nv + 1 end
                for _ in pairs(b.places) do np = np + 1 end
                local shipWord = b.accepted == 1 and "1 ship" or (tostring(b.accepted) .. " ships")
                local line
                local skipRetaskLog = false
                if nv == 1 and b.lastVerb then
                    local lv = tostring(b.lastVerb)
                    local place = (np <= 1 and b.lastPlace and b.lastPlace ~= "") and b.lastPlace
                        or (b.defaultSec ~= "" and b.defaultSec or "")
                    local phrase
                    if lv == "automine" then
                        phrase = "mine" .. (place ~= "" and (" in " .. place) or "")
                    elseif lv == "autotrade" then
                        phrase = "trade" .. (place ~= "" and (" in " .. place) or "")
                    elseif lv == "move_to" then
                        phrase = "move" .. (place ~= "" and (" to " .. place) or "")
                    elseif lv == "hold" then
                        phrase = "hold position" .. (place ~= "" and (" in " .. place) or "")
                    elseif lv == "prospect" then
                        local idList = {}
                        local allLogged = true
                        local tNow = now()
                        for sid, si in pairs(b.ships or {}) do
                            if si.done and si.accepted then
                                idList[#idList + 1] = sid
                                local lt = AI_Influence._govProspectLogged and AI_Influence._govProspectLogged[gid .. ":" .. sid]
                                if not lt or (tNow - lt) > 5 then allLogged = false end
                            end
                        end
                        table.sort(idList)
                        skipRetaskLog = (#idList > 0 and allLogged)
                        local whoTxt = (#idList > 0) and table.concat(idList, ", ") or shipWord
                        local govTitle = AI_Influence.GovTitle(b.gov)
                        phrase = "prospect" .. (place ~= "" and (" in " .. place) or "")
                        line = govTitle .. " dispatched " .. whoTxt .. " to " .. phrase .. "."
                    else
                        phrase = lv:gsub("_", " ") .. (place ~= "" and (" " .. place) or "")
                    end
                    line = line or (AI_Influence.GovTitle(b.gov) .. " sent " .. shipWord .. " to " .. phrase .. ".")
                else
                    local where = (np == 1 and b.lastPlace and b.lastPlace ~= "") and (" in " .. b.lastPlace)
                        or (b.defaultSec ~= "" and (" in " .. b.defaultSec) or "")
                    line = AI_Influence.GovTitle(b.gov) .. " re-tasked " .. shipWord .. where .. "."
                end
                if not skipRetaskLog then
                    AI_Influence.GovLogRecord(line, "retask:" .. batchId, now())
                end
            end
            AI_Influence.GovFlushBatchReport(b, false)
        end
    end
end

-- #574 HOW OFTEN A GOVERNOR WRITES TO THE PLAYER. Ken (screenshot: a GOVERNOR comm every 5 minutes for hours): "way too
-- frequent, lets dial this back by a lot". The #534 rule let ANY change in the hostile count through, and X4 hostile
-- counts flicker every tick. Now: a routine report at most once an hour; a NEW threat (hostiles appear from none, or
-- jump by 3+) or one of his ships under fire may report sooner, but never more than once per 10 minutes. His reviews
-- and orders are unchanged - only what reaches the player's inbox is dialled back.
-- #670 (Ken, again: "the governor sends way too many sit reps"; live: "due: under fire" every ~10 minutes for hours - the
-- SAME fight re-qualified every time). Under fire is news once per situation: urgent carries a KEY (the ship under fire),
-- and the same key is not urgent again - it waits for the hourly report. A threat is news when hostiles appear from none
-- or at least double (and by 3+), not when the count drifts.
AI_Influence.GOV_REPORT = { ROUTINE = 3600, URGENT = 600, THREAT_JUMP = 3,
                            MODE = 2 }   -- SETTINGS (aic_tune.lua): 0 OFF, 1 URGENT ONLY, 2 HOURLY (and urgent)
function AI_Influence.GovUrgentKey(urgent)
    if urgent == nil or urgent == false or urgent == "" then return nil end
    if urgent == true then return "urgent" end
    local u = tostring(urgent)
    return u:match("%u%u%u%-%d%d%d") or u:sub(1, 60)
end
function AI_Influence.GovReportDue(last, t, hostn, urgent)
    local mode = tonumber(AI_Influence.GOV_REPORT.MODE) or 2
    if mode <= 0 then return false, "reports off" end   -- SETTINGS: he governs as before; nothing reaches your inbox
    if type(last) ~= "table" then
        if mode == 1 and not AI_Influence.GovUrgentKey(urgent) and (tonumber(hostn) or 0) <= 0 then return false, "held (urgent only)" end
        return true, "first"
    end
    local C = AI_Influence.GOV_REPORT
    local age = (tonumber(t) or 0) - (tonumber(last.t) or 0)
    local h, lh = tonumber(hostn) or 0, tonumber(last.hostn) or 0
    local key = AI_Influence.GovUrgentKey(urgent)
    local fresh = key ~= nil and key ~= last.ukey
    local threat = (lh == 0 and h > 0) or (h >= 2 * lh and h - lh >= C.THREAT_JUMP)
    if (fresh or threat) and age >= C.URGENT then return true, fresh and "under fire" or "new threat" end
    if age >= C.ROUTINE and mode >= 2 then return true, "routine" end
    return false, "held"
end

report = function(f, gid, text, opts)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return false end
    opts = type(opts) == "table" and opts or {}
    local last = AI_Influence._govReported[gid]
    local hn = tostring(f.hostn or "0")
    local sitFp = tostring(opts.sitFp or "")
    local due, why = AI_Influence.GovReportDue(last, now(), hn, f.urgent)
    local actMode = AI_Influence.GovActMode and AI_Influence.GovActMode() or 0
    if actMode >= 1 then
        local repMode = tonumber(AI_Influence.GOV_REPORT.MODE) or 2
        if repMode <= 0 then
            due, why = false, "reports off"
        elseif repMode == 1 then
            if not due then
                due = false
            elseif type(last) == "table" and sitFp ~= "" and tostring(last.sitFp or "") == sitFp then
                local urgentEsc = (why == "under fire" or why == "new threat")
                if not urgentEsc then
                    due, why = false, "unchanged situation"
                end
            end
        elseif opts.acted then
            due, why = true, "after-action"
        elseif opts.hasDecision then
            local sameSit = type(last) == "table" and sitFp ~= "" and tostring(last.sitFp or "") == sitFp
            if sameSit and not due then
                due, why = false, "unchanged decision"
            else
                due, why = true, "decision needed"
            end
        elseif type(last) == "table" and sitFp ~= "" and tostring(last.sitFp or "") == sitFp then
            local urgentEsc = (why == "under fire" or why == "new threat")
            if not urgentEsc then
                due, why = false, "unchanged situation"
            end
        end
    end
    if not due then
        -- SETTINGS: OFF / URGENT ONLY hold a governor's FIRST report too - there may be no previous one (`last` nil)
        log("REPORT " .. gid .. " held (" .. tostring(why) .. (type(last) == "table" and ("; reported " .. math.floor(now() - (tonumber(last.t) or 0))
            .. "s ago; hostiles " .. tostring(last.hostn) .. " -> " .. hn) or "") .. ")")
        return false
    end
    log("REPORT " .. gid .. " due: " .. tostring(why))
    local ukey = AI_Influence.GovUrgentKey(f.urgent) or (type(last) == "table" and last.ukey) or ""
    AI_Influence._govReported[gid] = { t = now(), hostn = hn, ukey = (ukey ~= "" and ukey or nil), sitFp = (sitFp ~= "" and sitFp or nil) }
    if gid ~= "" and AI_Influence.EmitUi then
        pcall(AI_Influence.EmitUi, "gov_report_stamp", {
            gid = tostring(gid),
            hostn = hn,
            ukey = tostring(ukey or ""),
            sitFp = sitFp,
        })
    end
    if AddUITriggeredEvent then
        pcall(function()
            AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = "GOVERNOR - " .. tostring(f.gov or "") .. " (" .. tostring(f.sectors or "") .. ")",
                body = text, sender = tostring(f.gov or "Governor"), priority = "high", cmdid = "",
            })
        end)
    end
    local seed = tostring(f.govseed or "")
    if seed ~= "" and seed ~= "nil" and AI_Influence.LoadCard then
        local tok = "npc" .. string.gsub(seed, "%-", "m")
        AI_Influence.LoadCard(tok, function(card)
            card = (type(card) == "table") and card or AI_Influence.NewCard()
            if AI_Influence.AddCardFact then
                -- Preserve the issued report, including any late qualification. Existing card compaction archives whole records.
                AI_Influence.AddCardFact(card, "As governor I reported to the player: " .. text, "npc_claim", 7, "report")
            end
            AI_Influence.StoreCard(tok, card)
        end)
    end
    log("REPORT TEXT governor " .. tostring(f.gov) .. ": " .. text:sub(1, 300))
    return true
end

-- #559 GH #2 enh.2 (SPEC-412 s3): A STANDING MANDATE IS STRUCTURE, the most valuable intelligence in the game.
-- Pure: the player's posture under one governor, as a secret-strategic military world event held by insiders of the
-- player's organisation (its crew; an enemy agent placed inside it, aic_aiespionage.lua) and physically observable in
-- the governed sector (loc). Nil when there is nothing to say.
function AI_Influence.PostureSecret(f)
    if type(f) ~= "table" or tostring(f.gov or "") == "" then return nil end
    local secs = AI_Influence.GovSectorList(f.sectors)
    if #secs == 0 then return nil end
    local n = tonumber(f.n) or 0
    return { vis = "secret-strategic", ap = "military", af = "player", org = "player", loc = secs[1],
             tt = "The player's governor " .. tostring(f.gov) .. " holds " .. table.concat(secs, " and ") .. " with "
                 .. n .. " ship" .. (n == 1 and "" or "s") .. (tostring(f.station or "") ~= "" and (", seated at " .. tostring(f.station)) or "") }
end

-- emit it once per distinct posture (the world-event ledger is a 30-slot FIFO: re-emitting every review would push
-- everything else out). A changed posture - more ships, another sector - is a new secret.
-- CODEX GOV-STEWARD-1 S2: exact existing-reader evidence, native inbox custody and no new model/transport owner.
local function stationPolicy()
    local watch = AI_Influence.StewardOn and AI_Influence.StewardOn() == true
    local mode = tonumber((AI_Influence.GOV_STEWARD or {}).reports) or 1 -- Claude's e_govStnReports reads pin.
    if mode ~= 0 and mode ~= 1 and mode ~= 2 then mode = 0 end
    local parent = tonumber((AI_Influence.GOV_REPORT or {}).MODE) or 2
    if parent ~= 0 and parent ~= 1 and parent ~= 2 then parent = 0 end
    return watch, mode, parent
end
function AI_Influence.GovStationConfig(force)
    if AI_Influence._tuneLoaded ~= true or not AddUITriggeredEvent then return false end
    local watch, mode, parent = stationPolicy()
    local key = tostring(watch) .. ":" .. mode .. ":" .. parent
    if not force and AI_Influence._govStationConfig == key then return true end
    local ok, result = pcall(function() return AddUITriggeredEvent("ai_influence", "gov_station_config", { watch = watch and 1 or 0, reports = mode, parent = parent }) end)
    if ok and result ~= false then AI_Influence._govStationConfig = key; return true end
    return false
end
function AI_Influence.GovStationPrint(pic)
    if type(pic) ~= "table" or pic.available ~= true or not AI_Influence.StewardPrint
        or type(pic.all) ~= "table" or type(pic.rows) ~= "table" or type(pic.total) ~= "number"
        or pic.total ~= #pic.all or type(pic.troubled) ~= "number" or pic.troubled < 0 or pic.troubled > pic.total then return nil end
    local ok, text = pcall(AI_Influence.StewardPrint, pic)
    if not ok or type(text) ~= "string" then return nil end
    -- Native stores the exact escaped string; compare like with like. Never a lossy hash or a raw '|' in the review wire.
    return (text:gsub("[%%|=]", function(c) return string.format("%%%02X", string.byte(c)) end))
end
local function stationBound(f)
    local at = tonumber(f.stnnow)
    return AI_Influence._tuneLoaded == true and tostring(f.revseat or "") ~= "" and tostring(f.revbranch or "") ~= ""
        and tostring(f.govseed or "") ~= "" and at and at == at and at >= 0 and at < math.huge
end
function AI_Influence.GovStationDue(f, pic)
    local watch, mode, parent = stationPolicy()
    if not watch or mode == 0 or parent ~= 2 or not stationBound(f) then return false, nil, "station reports off or context unread" end
    local fp = AI_Influence.GovStationPrint(pic)
    if fp == nil then return false, nil, "stations unread" end
    if tostring(f.stnpending or "") == "1" then return false, fp, "pending" end
    local known = tostring(f.stnknown or "") == "1"
    if mode == 1 and ((known and fp == tostring(f.stnprint or "")) or (not known and fp == "")) then return false, fp, "unchanged" end
    if not known and fp == "" and (tonumber(pic.total) or 0) == 0 then return false, fp, "initial empty" end
    local tn, last = tonumber(f.stnnow), tonumber(f.stnat)
    if last and last >= 0 and (last > tn or tn - last < AI_Influence.GOV_REPORT.ROUTINE) then return false, fp, "station report interval" end
    -- Reuse the established parent report rule; this eligibility check never advances either clock.
    local prior = AI_Influence._govReported[tostring(f.govid or "")]
    if type(prior) == "table" and prior.stationKey and tostring(prior.stationBranch or "") ~= tostring(f.revbranch or "") then prior = nil end
    local due = AI_Influence.GovReportDue(prior, now(), 0, nil)
    if not due then return false, fp, "parent report interval" end
    return true, fp, "due"
end
function AI_Influence.GovStationRecord(pic)
    if AI_Influence.GovStationPrint(pic) == nil then return "" end
    if tonumber(pic.total) == 0 then return "The completed reading found no owned stations in the governed sectors." end
    local lines = {}
    for _, r in ipairs(pic.rows or {}) do
        if #lines >= 8 then break end
        lines[#lines + 1] = AI_Influence.StewardRowText(r, true)
    end
    if #lines == 0 then lines[1] = "No upkeep issue was raised in the complete reading of " .. tostring(pic.total) .. " station(s)." end
    if (tonumber(pic.omitted) or 0) > 0 then lines[#lines + 1] = tostring(pic.omitted) .. " more station(s) need attention." end
    if (tonumber(pic.quiet) or 0) > 0 and #(pic.rows or {}) > 0 then lines[#lines + 1] = "At " .. tostring(pic.quiet) .. " other station(s), nothing was raised." end
    return table.concat(lines, "\n")
end
function AI_Influence.GovStationRetry(f)
    local watch, mode, parent = stationPolicy()
    if not watch or mode == 0 or parent ~= 2 or not stationBound(f) or not AddUITriggeredEvent then return false end
    local ok, result = pcall(function() return AddUITriggeredEvent("ai_influence", "gov_station_retry", { gid = tostring(f.govid), seed = tostring(f.govseed),
        seat = tostring(f.revseat), branch = tostring(f.revbranch), sectors = tostring(f.sectors), mandate = tostring(f.mandate) }) end)
    return ok and result ~= false
end
function AI_Influence.GovStationSend(f, pic, text)
    local watch, mode, parent = stationPolicy()
    if not watch or mode == 0 or parent ~= 2 or not stationBound(f) or not AddUITriggeredEvent then return false end
    text = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
    local fp, record = AI_Influence.GovStationPrint(pic), AI_Influence.GovStationRecord(pic)
    if text == "" or fp == nil or record == "" then return false end
    local body = text .. "\n\nStation readings recorded for this review:\n" .. record
    if tostring(f.stationonly or "") == "1" then body = body .. "\nNo ship orders or security requests were issued by this station review." end
    local ok, result = pcall(function() return AddUITriggeredEvent("ai_influence", "gov_station_report", { gid = tostring(f.govid), seed = tostring(f.govseed),
        seat = tostring(f.revseat), branch = tostring(f.revbranch), sectors = tostring(f.sectors), mandate = tostring(f.mandate),
        observed = tonumber(f.stnnow), stamp = tostring(f.stnnow), fp = fp, body = body, hostn = tostring(f.hostn or "0") }) end)
    return ok and result ~= false
end
function AI_Influence.GovStationDelivered(_, raw)
    raw = tostring(raw or "")
    local head, body = raw:match("^(.-)|body=(.*)$")
    if not head or body == "" then return false end
    local p = parse(head)
    if p.status ~= "inbox" or not p.key or p.key == "" or not p.gid or p.gid == "" or not p.seed or not p.seed:match("^%-?%d+$")
        or not p.branch or p.branch == "" then return false end
    local function sameBranch()
        local ok, j = pcall(function() return AI_Influence.JournalStatus and AI_Influence.JournalStatus() end)
        return ok and type(j) == "table" and tostring(j.branch or "") == tostring(p.branch or "")
    end
    if not sameBranch() then return false end
    local at, current = tonumber(p.at), tonumber(p.now)
    if not at or not current or at ~= at or current ~= current or at < 0 or current < at or current == math.huge then return false end
    local age = current - at
    local prior = AI_Influence._govReported[p.gid]
    if type(prior) == "table" and prior.stationKey and tostring(prior.stationBranch or "") ~= tostring(p.branch) then prior = nil end
    -- An inbox acknowledgement can replay after a delayed callback. Preserve the first clock for that identity,
    -- and never let an older notice move a later actual report backwards.
    if type(prior) ~= "table" or (prior.stationKey ~= p.key and (not tonumber(prior.stationAt) or at > tonumber(prior.stationAt))) then
        local delivered, priorTime = now() - age, type(prior) == "table" and tonumber(prior.t)
        if priorTime and priorTime == priorTime and priorTime > delivered then delivered = priorTime end
        local pend = AI_Influence._govPendingSitFp and AI_Influence._govPendingSitFp[p.gid] or nil
        if AI_Influence._govPendingSitFp then AI_Influence._govPendingSitFp[p.gid] = nil end
        local pendSitFp = (type(pend) == "table" and pend.sitFp) or (type(prior) == "table" and prior.sitFp) or nil
        local pendUkey = (type(pend) == "table" and pend.ukey) or (type(prior) == "table" and prior.ukey) or nil
        AI_Influence._govReported[p.gid] = {
            t = delivered,
            hostn = tostring(p.hostn or "0"),
            ukey = pendUkey,
            sitFp = pendSitFp,
            stationKey = p.key,
            stationAt = at,
            stationBranch = p.branch,
        }
        if pendSitFp and p.gid ~= "" and AI_Influence.EmitUi then
            pcall(AI_Influence.EmitUi, "gov_report_stamp", {
                gid = tostring(p.gid),
                hostn = tostring(p.hostn or "0"),
                ukey = tostring(pendUkey or ""),
                sitFp = tostring(pendSitFp),
            })
        end
        local meta = AI_Influence._govBySeed and AI_Influence._govBySeed[tostring(p.seed)] or nil
        local gname = (meta and AI_Influence.GovCleanName(meta.gov) ~= "") and AI_Influence.GovTitle(meta.gov) or "Station manager"
        local secStr = (meta and type(meta.sectors) == "table" and #meta.sectors > 0) and table.concat(meta.sectors, " + ") or ""
        AI_Influence.GovLogRecord(gname .. " sent a station digest" .. (secStr ~= "" and (" for " .. secStr) or "") .. ".",
            "stndigest:" .. tostring(p.key), delivered)
    end
    if not AI_Influence.WithCard or not AI_Influence.AddCardFact then return true end
    local token, fact = "npc" .. p.seed:gsub("%-", "m"), "As governor I reported to the player: " .. body
    AI_Influence.WithCard(token, function(card)
        if not sameBranch() then return AI_Influence._cardSkipWrite end
        for _, row in ipairs(card.facts or {}) do if row.t == fact then return AI_Influence._cardSkipWrite end end
        AI_Influence.AddCardFact(card, fact, "npc_claim", 7, "report")
    end)
    return true
end
if RegisterEvent then RegisterEvent("AIChat.govstation_delivered", AI_Influence.GovStationDelivered) end
-- END CODEX GOV-STEWARD-1 S2

function AI_Influence.PostureEmit(f)
    local sx = AI_Influence.PostureSecret(f)
    if not (sx and AI_Influence.AddWorldEvent) then return false end
    for _, e in ipairs(AI_Influence._worldEvents or {}) do
        if e.tt == sx.tt then return false end
    end
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    AI_Influence._worldEvents = AI_Influence.AddWorldEvent(AI_Influence._worldEvents or {}, "posture", "player", "", "", day, sx)
    if AI_Influence.PersistWorldEvents then pcall(AI_Influence.PersistWorldEvents) end   -- #898 F3
    log("POSTURE secret recorded: " .. sx.tt)
    return true
end

-- #113 admission follows #670 civilian authority, using the same roster predicate as the order gate.
-- Military rows stay visible for awareness. A roster we cannot parse is not proof of no civilian capacity.
function AI_Influence.GovReviewScope(f, ask)
    if tostring(f.reqonly or "") == "1" then return "request-only" end
    local ships = AI_Influence.GovRosterParse(f.roster)
    if #ships == 0 then return "regular" end
    for _, ship in ipairs(ships) do
        if not AI_Influence.GovIsMilitary(ship) then return "regular" end
    end
    local hostn = tonumber(f.hostn)
    if not hostn or hostn ~= hostn or hostn < 0 or hostn == math.huge then return "regular" end
    if hostn == 0 then return "quiet", "no civilian ships to task and no hostiles" end
    if ask ~= true then return "quiet", "no civilian ships to task; security requests are off or unavailable" end
    return "request-only"
end

local function memoryClock()
    local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end)
    return (ok and tonumber(t)) or gnow()
end
local function abandonMemory(gid, run, why)
    if AI_Influence._govBusy[gid] == run then AI_Influence._govBusy[gid] = nil end
    if AI_Influence.LlmRelease then AI_Influence.LlmRelease(run.ticket, why) end
    log("GOVMEM " .. gid .. " " .. why .. " - no call")
end
function AI_Influence.GovDecodeReview(reply)
    local obj = (AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(reply))
        or (AI_Influence.DecodeJsonObject and AI_Influence.DecodeJsonObject(reply)) or nil
    return type(obj) == "table" and obj or nil
end
-- GEMINI SPEC-GOV-ACT-1 (#209): governor station care, discretionary allowance, and persistent MD report stamps.
AI_Influence.GOV_ACT = AI_Influence.GOV_ACT or {}
if AI_Influence.GOV_ACT.mode == nil then AI_Influence.GOV_ACT.mode = 1 end       -- 0 REPORT ONLY, 1 STATION CARE*, 2 STATION CARE + ALLOWANCE
if AI_Influence.GOV_ACT.dayCap == nil then AI_Influence.GOV_ACT.dayCap = 100000 end -- Cr per game day (86400s)
if AI_Influence.GOV_ACT.careCooldown == nil then AI_Influence.GOV_ACT.careCooldown = 3600 end

AI_Influence.GOV_STATION_VERBS = {
    drones_auto = true,
    buy_ware = true,
    fund_station = true,
    propose_build = true,
}

AI_Influence._govAllow = AI_Influence._govAllow or {}
AI_Influence._govCare = AI_Influence._govCare or {}
AI_Influence._govProposals = AI_Influence._govProposals or {}
AI_Influence._govActLog = AI_Influence._govActLog or {}
AI_Influence._govActPend = AI_Influence._govActPend or {}

local GOV_BUILD_MODULES = {
    habitation = "habitation",
    housing = "habitation",
    habitat = "habitation",
    storage = "storage",
    container_storage = "container storage",
    solid_storage = "solid storage",
    liquid_storage = "liquid storage",
    dock = "docking bay",
    pier = "pier",
    production = "production module",
    defence = "defence module",
    defense = "defence module",
}

function AI_Influence.GovActMode()
    local c = AI_Influence.GOV_ACT
    if type(c) ~= "table" or c.mode == false then return 0 end
    local m = tonumber(c.mode)
    if m == nil then return 1 end
    m = math.floor(m)
    if m <= 0 then return 0 end
    if m >= 2 then return 2 end
    return 1
end

function AI_Influence.GovActDayCap()
    local c = AI_Influence.GOV_ACT
    local cap = type(c) == "table" and tonumber(c.dayCap) or nil
    if cap == nil or cap ~= cap then return 100000 end
    cap = math.floor(cap)
    if cap < 0 then return 0 end
    if cap > 50000000 then return 50000000 end
    return cap
end

function AI_Influence.GovActConfig(force)
    if AI_Influence._tuneLoaded ~= true then return false end
    local mode = AI_Influence.GovActMode()
    local cap = AI_Influence.GovActDayCap()
    local key = tostring(mode) .. ":" .. tostring(cap)
    if not force and AI_Influence._govActConfig == key then return true end
    if AI_Influence.EmitUi then
        local ok, r = pcall(AI_Influence.EmitUi, "gov_act_cfg", { mode = mode, dayCap = cap })
        if ok and r ~= false then
            AI_Influence._govActConfig = key
            return true
        end
    end
    return false
end

function AI_Influence.SetGovActMode(v)
    AI_Influence.GOV_ACT = AI_Influence.GOV_ACT or {}
    local m = tonumber(v)
    if m == nil then m = (v == false) and 0 or 1 end
    m = math.floor(m)
    if m <= 0 then m = 0 elseif m >= 2 then m = 2 else m = 1 end
    AI_Influence.GOV_ACT.mode = m
    AI_Influence.GovActConfig(true)
    return true
end

function AI_Influence.SetGovActDayCap(v)
    AI_Influence.GOV_ACT = AI_Influence.GOV_ACT or {}
    local cap = tonumber(v)
    if cap == nil or cap ~= cap then return false end
    cap = math.max(0, math.min(50000000, math.floor(cap)))
    AI_Influence.GOV_ACT.dayCap = cap
    AI_Influence.GovActConfig(true)
    return true
end

function AI_Influence.GovActAllowance(gid, nowSec)
    gid = tostring(gid or "")
    local cap = AI_Influence.GovActDayCap()
    local rec = (gid ~= "" and AI_Influence._govAllow) and AI_Influence._govAllow[gid] or nil
    local curDay
    if tonumber(nowSec) ~= nil then
        curDay = math.floor(math.max(0, tonumber(nowSec)) / 86400)
    elseif type(AI_Influence._govMdClock) == "table" and tonumber(AI_Influence._govMdClock.md) ~= nil then
        local elapsed = math.max(0, now() - (tonumber(AI_Influence._govMdClock.rt) or now()))
        curDay = math.floor(math.max(0, AI_Influence._govMdClock.md + elapsed) / 86400)
    elseif type(rec) == "table" and tonumber(rec.day) ~= nil then
        curDay = math.floor(math.max(0, tonumber(rec.day)))
    else
        curDay = math.floor(math.max(0, now()) / 86400)
    end
    local spent = 0
    if type(rec) == "table" and tonumber(rec.day) == curDay then
        spent = math.max(0, math.floor(tonumber(rec.spent) or 0))
    end
    return {
        day = curDay,
        spent = spent,
        cap = cap,
        remaining = math.max(0, cap - spent),
    }
end

local function cleanSit(x)
    return tostring(x or ""):gsub("[%c|;]", " ")
end

function AI_Influence.GovSituationKey(f, stationPic)
    f = type(f) == "table" and f or {}
    local h = math.floor(math.max(0, tonumber(f.hostn) or 0))
    local hb = (h == 0) and "0" or (h <= 2 and "low" or "high")
    local uk = cleanSit(AI_Influence.GovUrgentKey(f.urgent) or "")
    local stFp = ""
    if type(stationPic) == "table" and stationPic.available == true and AI_Influence.GovStationPrint then
        stFp = cleanSit(AI_Influence.GovStationPrint(stationPic) or "")
    end
    return "h=" .. hb .. ";u=" .. uk .. ";s=" .. stFp
end

function AI_Influence.GovHydrateStamp(gid, f)
    gid = tostring(gid or "")
    if gid == "" or type(f) ~= "table" then return end
    local mdn = tonumber(f.mdnow)
    if mdn and mdn >= 0 and mdn == mdn then
        AI_Influence._govMdClock = { md = math.floor(mdn), rt = now() }
    end
    local fbr = tostring(f.revbranch or "")
    if fbr ~= "" and AI_Influence._govAllowBranch ~= fbr then
        AI_Influence._govAllow = {}
        AI_Influence._govAllowBranch = fbr
    end
    local rt = tonumber(f.rept)
    if rt and rt >= 0 then
        local mdNow = tonumber(f.mdnow) or tonumber(f.stnnow) or rt
        local age = math.max(0, mdNow - rt)
        local stampedT = now() - age
        local cur = AI_Influence._govReported[gid]
        if type(cur) ~= "table" or (tonumber(cur.t) or -math.huge) < stampedT - 1 then
            local uk = tostring(f.repuk or "")
            local sit = tostring(f.repsit or "")
            AI_Influence._govReported[gid] = {
                t = stampedT,
                hostn = tostring(f.reph or "0"),
                ukey = (uk ~= "" and uk or nil),
                sitFp = (sit ~= "" and sit or nil),
            }
        end
    end
    local aday = tonumber(f.allowday)
    if aday and aday >= 0 then
        aday = math.floor(aday)
        local aspent = math.max(0, math.floor(tonumber(f.allowspent) or 0))
        local acap = math.max(0, math.floor(tonumber(f.allowcap) or AI_Influence.GovActDayCap()))
        local cur = AI_Influence._govAllow[gid]
        if type(cur) ~= "table" or tonumber(cur.day) ~= aday or aspent > (tonumber(cur.spent) or 0) then
            AI_Influence._govAllow[gid] = { day = aday, spent = aspent, cap = acap }
        end
    end
    local cat = tonumber(f.careat)
    if cat and cat >= 0 then
        local mdNow = tonumber(f.mdnow) or tonumber(f.stnnow) or cat
        local age = math.max(0, mdNow - cat)
        local cfp = tostring(f.carefp or "")
        AI_Influence._govCare = AI_Influence._govCare or {}
        local cur = AI_Influence._govCare[gid]
        local branchChanged = (fbr ~= "" and type(cur) == "table" and tostring(cur.branch or "") ~= "" and tostring(cur.branch or "") ~= fbr)
        if branchChanged or type(cur) ~= "table" or (tonumber(cur.mdAt) or -math.huge) < cat then
            AI_Influence._govCare[gid] = {
                t = now() - age,
                mdAt = cat,
                fp = cfp,
                branch = (fbr ~= "" and fbr or nil),
            }
        end
    end
end

function AI_Influence.GovStampCare(gid, fp, mdNow, branch)
    gid = tostring(gid or "")
    if gid == "" then return false end
    fp = tostring(fp or "")
    local mdn = tonumber(mdNow)
    AI_Influence._govCare = AI_Influence._govCare or {}
    AI_Influence._govCare[gid] = {
        t = now(),
        mdAt = (mdn and mdn >= 0) and math.floor(mdn) or nil,
        fp = fp,
        branch = (tostring(branch or "") ~= "" and tostring(branch) or nil),
    }
    if AI_Influence.EmitUi then
        pcall(AI_Influence.EmitUi, "gov_care_stamp", { gid = gid, fp = fp })
    end
    return true
end

function AI_Influence.GovActSync(raw)
    local p = (type(raw) == "table") and raw or parse(raw)
    local mdn = tonumber(p.mdnow)
    if mdn and mdn >= 0 and mdn == mdn then
        AI_Influence._govMdClock = { md = math.floor(mdn), rt = now() }
    end
    local day = tonumber(p.day)
    if day == nil or day ~= day or day < 0 then return false end
    day = math.floor(day)
    local br = tostring(p.branch or "")
    if br ~= "" and AI_Influence._govAllowBranch ~= br then
        AI_Influence._govAllow = {}
        AI_Influence._govAllowBranch = br
    end
    if br ~= "" then AI_Influence._govAllowSyncedBranch = br end
    AI_Influence._govAllow = AI_Influence._govAllow or {}
    local cap = math.max(0, math.floor(tonumber(p.cap) or AI_Influence.GovActDayCap()))
    for entry in string.gmatch(tostring(p.allow or ""), "([^;]+)") do
        local gid, spentStr = entry:match("^([^:]+):(%d+)$")
        if gid and gid ~= "" and spentStr then
            local spent = math.max(0, math.floor(tonumber(spentStr) or 0))
            local cur = AI_Influence._govAllow[gid]
            if type(cur) ~= "table" or tonumber(cur.day) ~= day or spent > (tonumber(cur.spent) or 0) then
                AI_Influence._govAllow[gid] = { day = day, spent = spent, cap = cap }
            end
        end
    end
    local lapsedRaw = tostring(p.lapsed or "")
    if lapsedRaw ~= "" then
        for entry in string.gmatch(lapsedRaw, "([^;]+)") do
            local lgid, lat, lwhy, lseed, lst, lsec = entry:match("^([^%^]*)%^([^%^]*)%^([^%^]*)%^([^%^]*)%^([^%^]*)%^([^%^]*)$")
            if lgid and (lgid ~= "" or lst ~= "" or lsec ~= "") then
                AI_Influence._govRecordLapse(lgid, lat, lwhy, lseed, lst, lsec)
            end
        end
    end
    if AI_Influence._tuneLoaded == true then
        local wantMode = AI_Influence.GovActMode()
        local wantCap = AI_Influence.GovActDayCap()
        if tonumber(p.mode) ~= wantMode or tonumber(p.cap) ~= wantCap then
            AI_Influence.GovActConfig(true)
        end
    end
    return true
end

function AI_Influence.GovActRequestSync()
    if not AI_Influence.EmitUi then return false end
    local ok, r = pcall(AI_Influence.EmitUi, "gov_act_sync", {})
    return ok and r ~= false
end

local function normStId(raw)
    local s = tostring(raw or ""):upper()
    return s:match("(%u%u%u%-%d%d%d)") or s:match("^%s*([%w%-]+)%s*$")
end

function AI_Influence.GovStationScopeMap(pic)
    local byId, byName = {}, {}
    if type(pic) ~= "table" or pic.available ~= true then return byId, byName end
    for _, r in ipairs(type(pic.all) == "table" and pic.all or (type(pic.rows) == "table" and pic.rows or {})) do
        local id = tostring(r.id or r.idc or ""):upper()
        if id ~= "" then
            byId[id] = r
            local nm = tostring(r.name or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
            if nm ~= "" then byName[nm] = id end
        end
    end
    return byId, byName
end

local function defaultGovActEngine()
    return {
        stationId = function(stCode)
            return AI_Influence.StnIdOf and AI_Influence.StnIdOf(stCode) or nil
        end,
        isSupplyManual = function(id64)
            if not (C and id64) then return nil end
            local ok, v = pcall(function() return C.IsSupplyManual(id64, "units_trade") == true end)
            if ok then return v end
            return nil
        end,
        setSupplyManual = function(id64, manual)
            if not (C and id64) then return false end
            local ok = pcall(function() C.SetSupplyManual(id64, "units_trade", manual == true) end)
            return ok
        end,
        limitWares = function(stCode)
            return AI_Influence.StnLimitWares and AI_Influence.StnLimitWares(stCode) or nil
        end,
        isBuyable = function(id64, ware)
            if not (C and id64) then return nil end
            local ok, v = pcall(function() return C.GetContainerWareIsBuyable(id64, ware) == true end)
            if ok then return v end
            return nil
        end,
        setBuyable = function(id64, ware, allowed)
            if not (C and id64) then return false end
            local ok = pcall(function() C.SetContainerWareIsBuyable(id64, ware, allowed == true) end)
            return ok
        end,
        getBuyLimit = function(id64, ware)
            if not (C and id64) then return nil end
            local ok, v = pcall(function() return tonumber(C.GetContainerBuyLimit(id64, ware)) end)
            if ok then return v end
            return nil
        end,
        setBuyLimit = function(id64, ware, amt)
            if not (C and id64) then return false end
            local ok = pcall(function() C.SetContainerBuyLimitOverride(id64, ware, math.floor(tonumber(amt) or 0)) end)
            return ok
        end,
        dronesOnOrder = function(id64)
            if not (id64 and AI_Influence.GovFitOnOrder) then return nil end
            local ok, v = pcall(AI_Influence.GovFitOnOrder, id64)
            if ok and v ~= nil then return tonumber(v) end
            return nil
        end,
        stationMoney = function(id64)
            if not (id64 and GetComponentData) then return nil end
            local ok, v = pcall(GetComponentData, id64, "money")
            if ok and v ~= nil then return tonumber(v) end
            return nil
        end,
    }
end

local function actEngine()
    return AI_Influence._govActEngine or defaultGovActEngine()
end

local function resolveWareInfo(wantRaw, wares)
    if type(wares) ~= "table" then return nil end
    local w = tostring(wantRaw or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if w == "" then return nil end
    local wl = w:lower()
    local wn = wl:gsub("[%s%-]+", "")
    if wares[wl] then return wares[wl] end
    if wares[w] then return wares[w] end
    local exact, part = nil, {}
    for wid, info in pairs(wares) do
        local nm = tostring(info.name or ""):lower()
        local wLow = tostring(wid):lower()
        if wLow == wl or nm == wl or nm:gsub("[%s%-]+", "") == wn or wLow:gsub("_", "") == wn then
            exact = info
            break
        elseif #wl >= 3 and (nm:find(wl, 1, true) or wLow:find(wn, 1, true)) then
            part[#part + 1] = info
        end
    end
    if exact then return exact end
    if #part == 1 then return part[1] end
    return nil
end

function AI_Influence.GovExtractStationActions(obj)
    local raw = {}
    if type(obj) ~= "table" then return raw end
    if type(obj.station_actions) == "table" then
        for _, a in ipairs(obj.station_actions) do
            if type(a) == "table" then raw[#raw + 1] = a end
        end
    end
    if type(obj.orders) == "table" then
        local kept = {}
        for _, o in ipairs(obj.orders) do
            local vb = type(o) == "table" and tostring(o.verb or ""):lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
            if AI_Influence.GOV_STATION_VERBS[vb] then
                raw[#raw + 1] = o
            else
                kept[#kept + 1] = o
            end
        end
        obj.orders = kept
    end
    return raw
end

function AI_Influence.GovFilterStationActions(rawActions, pic, opts)
    opts = type(opts) == "table" and opts or {}
    local out, why, needsDecision = {}, {}, {}
    if type(rawActions) ~= "table" or #rawActions == 0 then
        return out, why, needsDecision
    end
    local mode = (opts.mode ~= nil) and tonumber(opts.mode) or AI_Influence.GovActMode()
    if mode <= 0 then
        for _, a in ipairs(rawActions) do
            local vb = type(a) == "table" and tostring(a.verb or "?") or "?"
            why[#why + 1] = vb .. ": governor authority is REPORT ONLY"
        end
        return out, why, needsDecision
    end
    local byId, byName = AI_Influence.GovStationScopeMap(pic)
    local maxAct = tonumber(opts.max) or (AI_Influence.GOV_MAX_PER_REVIEW or MAX_PER_REVIEW)
    local gid = tostring(opts.gid or "")
    local allow = opts.allow or AI_Influence.GovActAllowance(gid, opts.nowSec)
    local rem = math.max(0, math.floor(tonumber(allow.remaining) or 0))
    local seen = {}

    for _, a in ipairs(rawActions) do
        if type(a) == "table" then
            local vb = tostring(a.verb or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
            local rawSt = tostring(a.station or a.who or a.target or a.id or "")
            local stId = normStId(rawSt)
            if (not stId or not byId[stId]) and rawSt ~= "" then
                stId = byName[rawSt:lower():gsub("^%s+", ""):gsub("%s+$", "")] or stId
            end
            if not AI_Influence.GOV_STATION_VERBS[vb] then
                why[#why + 1] = vb .. " " .. rawSt .. ": not a station-care verb"
            elseif not stId or not byId[stId] then
                why[#why + 1] = vb .. " " .. rawSt .. ": station not in governor's governed sectors"
            elseif #out >= maxAct then
                why[#why + 1] = vb .. " " .. stId .. ": this review already ran " .. maxAct .. " station action(s)"
            elseif vb == "drones_auto" then
                local dk = "drones_auto:" .. stId
                if seen[dk] then
                    why[#why + 1] = vb .. " " .. stId .. ": duplicate"
                else
                    seen[dk] = true
                    out[#out + 1] = { verb = "drones_auto", station = stId, row = byId[stId] }
                end
            elseif vb == "buy_ware" then
                local wr = tostring(a.ware or a.target or ""):gsub("^%s+", ""):gsub("%s+$", "")
                if wr == "" then
                    why[#why + 1] = vb .. " " .. stId .. ": no ware named"
                else
                    local dk = "buy_ware:" .. stId .. ":" .. wr:lower()
                    if seen[dk] then
                        why[#why + 1] = vb .. " " .. stId .. " " .. wr .. ": duplicate"
                    else
                        seen[dk] = true
                        local lim = tonumber(a.limit or a.amount or a.count)
                        out[#out + 1] = { verb = "buy_ware", station = stId, ware = wr, limit = lim and math.floor(lim) or nil, row = byId[stId] }
                    end
                end
            elseif vb == "fund_station" then
                local amt = tonumber(a.amount or a.cr or a.credits or a.count)
                amt = amt and math.floor(amt) or 0
                if amt <= 0 then
                    why[#why + 1] = vb .. " " .. stId .. ": amount must be positive"
                elseif mode < 2 then
                    why[#why + 1] = vb .. " " .. stId .. ": allowance funding is off (requires player approval)"
                    needsDecision[#needsDecision + 1] = {
                        kind = "over_allowance", station = stId, amount = amt,
                        text = stId .. " needs " .. amt .. " Cr (governor allowance is OFF; requires your approval)",
                    }
                elseif rem <= 0 then
                    why[#why + 1] = vb .. " " .. stId .. ": daily allowance exhausted"
                    needsDecision[#needsDecision + 1] = {
                        kind = "over_allowance", station = stId, amount = amt,
                        text = stId .. " still needs " .. amt .. " Cr (daily allowance " .. tostring(allow.cap) .. " Cr exhausted)",
                    }
                else
                    local dk = "fund_station:" .. stId
                    if seen[dk] then
                        why[#why + 1] = vb .. " " .. stId .. ": duplicate"
                    else
                        seen[dk] = true
                        local capped = math.min(amt, rem)
                        if amt > rem then
                            needsDecision[#needsDecision + 1] = {
                                kind = "over_allowance", station = stId, amount = amt - capped,
                                text = stId .. " requested " .. amt .. " Cr (" .. (amt - capped) .. " Cr exceeds today's remaining allowance)",
                            }
                        end
                        rem = rem - capped
                        out[#out + 1] = { verb = "fund_station", station = stId, amount = capped, requested = amt, row = byId[stId] }
                    end
                end
            elseif vb == "propose_build" then
                local mr = tostring(a.module or a.kind or a.build or a.what or a.target or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
                local canon = GOV_BUILD_MODULES[mr] or GOV_BUILD_MODULES[mr:gsub("%s+", "_")]
                if not canon then
                    why[#why + 1] = vb .. " " .. stId .. ": module must be habitation, storage, dock, production, or defence"
                else
                    local dk = "propose_build:" .. stId .. ":" .. canon
                    if seen[dk] then
                        why[#why + 1] = vb .. " " .. stId .. " " .. canon .. ": duplicate"
                    else
                        seen[dk] = true
                        out[#out + 1] = { verb = "propose_build", station = stId, module = canon, row = byId[stId] }
                    end
                end
            end
        end
    end
    return out, why, needsDecision
end

local function appendActLog(gid, entry)
    AI_Influence._govActLog = AI_Influence._govActLog or {}
    local list = AI_Influence._govActLog[gid] or {}
    list[#list + 1] = entry
    while #list > 16 do table.remove(list, 1) end
    AI_Influence._govActLog[gid] = list
end

local function recordProposal(gid, prop)
    AI_Influence._govProposals = AI_Influence._govProposals or {}
    local list = AI_Influence._govProposals[gid] or {}
    for _, cur in ipairs(list) do
        if cur.station == prop.station and cur.module == prop.module then
            cur.at = prop.at
            return false, cur
        end
    end
    list[#list + 1] = prop
    while #list > 12 do table.remove(list, 1) end
    AI_Influence._govProposals[gid] = list
    return true, prop
end

function AI_Influence.GovExecStationActions(gid, f, actions, pic)
    gid = tostring(gid or "")
    f = type(f) == "table" and f or {}
    local res = { applied = {}, pendingFunds = {}, proposals = {}, skipped = {}, failed = {} }
    if type(actions) ~= "table" or #actions == 0 or AI_Influence.GovActMode() <= 0 then
        return res
    end
    local byId = AI_Influence.GovStationScopeMap(pic)
    local eng = actEngine()
    local who = (type(f.gov) == "string" and f.gov ~= "") and f.gov or "Governor"
    local ts = math.floor(now())

    local function logEngineAct(st, title, line)
        AI_Influence.GovLogRecord(who .. " (" .. st .. "): " .. line, "govact:" .. gid .. ":" .. st .. ":" .. tostring(ts) .. ":" .. tostring(#res.applied + #res.proposals), ts)
        if AI_Influence.EmitUi and gid ~= "" then
            pcall(AI_Influence.EmitUi, "gov_act_log", { gid = gid, title = title, text = who .. ": " .. line })
        end
    end

    for i, act in ipairs(actions) do
        local st = tostring(act.station or "")
        if st == "" or not byId[st] then
            res.failed[#res.failed + 1] = act.verb .. " " .. st .. ": outside governor scope"
        elseif act.verb == "drones_auto" then
            local id64 = eng.stationId(st)
            local before = nil
            if id64 then before = eng.isSupplyManual(id64) end
            if before == false then
                res.skipped[#res.skipped + 1] = st .. " already uses automatic cargo-drone supply"
            elseif not id64 or before == nil then
                res.failed[#res.failed + 1] = "drones_auto " .. st .. ": station unavailable"
            else
                local okCall = eng.setSupplyManual(id64, false)
                local after = nil
                if okCall then after = eng.isSupplyManual(id64) end
                if okCall and after == false then
                    local sum = "set " .. st .. " to buy its own cargo drones automatically"
                    res.applied[#res.applied + 1] = { verb = "drones_auto", station = st, summary = sum }
                    appendActLog(gid, { verb = "drones_auto", station = st, detail = sum, at = ts })
                    logEngineAct(st, "Governor Station Supply - " .. st, sum .. ".")
                    AI_Influence._steward = nil
                else
                    res.failed[#res.failed + 1] = "drones_auto " .. st .. ": engine read-back stayed manual"
                end
            end
        elseif act.verb == "buy_ware" then
            local id64 = eng.stationId(st)
            local wares = eng.limitWares(st)
            local info = resolveWareInfo(act.ware, wares)
            if not id64 or not wares then
                res.failed[#res.failed + 1] = "buy_ware " .. st .. " " .. tostring(act.ware) .. ": station books unavailable"
            elseif not info or info.handled ~= true or (tonumber(info.plimit) or 0) < 1 then
                res.failed[#res.failed + 1] = "buy_ware " .. st .. " " .. tostring(act.ware) .. ": ware not handled or no storage allocation"
            else
                local wid = tostring(info.ware)
                local nm = tostring(info["name"] or "")
                local wname = (nm ~= "") and nm or wid
                local plimit = math.floor(tonumber(info.plimit) or 0)
                local target = math.max(1, math.min(plimit, math.floor(tonumber(act.limit) or plimit)))
                local curBuy = eng.isBuyable(id64, wid)
                local curLim = math.floor(tonumber(eng.getBuyLimit(id64, wid)) or -1)
                if curBuy == true and curLim >= target then
                    res.skipped[#res.skipped + 1] = wname .. " buy offer already open at " .. st
                else
                    local okB = (curBuy == true) or eng.setBuyable(id64, wid, true)
                    local okL = (curLim >= target) or eng.setBuyLimit(id64, wid, target)
                    local afterB = okB and eng.isBuyable(id64, wid)
                    local afterL = okL and tonumber(eng.getBuyLimit(id64, wid))
                    if okB and okL and afterB == true and afterL and math.floor(afterL) >= target then
                        local sum = "opened a buy offer for " .. wname .. " at " .. st .. " (limit " .. tostring(target) .. ")"
                        res.applied[#res.applied + 1] = { verb = "buy_ware", station = st, ware = wid, limit = target, summary = sum }
                        appendActLog(gid, { verb = "buy_ware", station = st, ware = wid, detail = sum, at = ts })
                        logEngineAct(st, "Governor Trade Order - " .. st, sum .. ".")
                        AI_Influence._steward = nil
                    else
                        res.failed[#res.failed + 1] = "buy_ware " .. st .. " " .. wid .. ": engine read-back failed"
                    end
                end
            end
        elseif act.verb == "fund_station" then
            if AI_Influence.GovActMode() < 2 then
                res.failed[#res.failed + 1] = "fund_station " .. st .. ": allowance funding is off"
            else
                local amt = math.max(0, math.floor(tonumber(act.amount) or 0))
                local tx = "gaf_" .. gid .. "_" .. st .. "_" .. tostring(ts) .. "_" .. tostring(i)
                if amt > 0 and AI_Influence.EmitUi then
                    local okEmit = pcall(AI_Influence.EmitUi, "gov_act_fund", {
                        gid = gid, st = st, amt = amt, gov = who, tx = tx,
                    })
                    if okEmit then
                        AI_Influence._govActPend[tx] = { gid = gid, st = st, amt = amt, gov = who, t = ts }
                        res.pendingFunds[#res.pendingFunds + 1] = { station = st, amount = amt, tx = tx }
                    else
                        res.failed[#res.failed + 1] = "fund_station " .. st .. ": failed to queue MD transfer"
                    end
                else
                    res.failed[#res.failed + 1] = "fund_station " .. st .. ": transfer unavailable"
                end
            end
        elseif act.verb == "propose_build" then
            local modName = tostring(act.module or "module")
            local ptext = "proposed adding " .. modName .. " at " .. st .. " (needs commander build plan)"
            local isNew = recordProposal(gid, {
                station = st,
                module = modName,
                at = ts,
                text = ptext,
            })
            if isNew then
                res.proposals[#res.proposals + 1] = { station = st, module = modName, summary = ptext }
                appendActLog(gid, { verb = "propose_build", station = st, module = modName, detail = ptext, at = ts })
                logEngineAct(st, "Governor Build Proposal - " .. st, ptext .. ".")
            else
                res.skipped[#res.skipped + 1] = ptext .. " already proposed"
            end
        end
    end
    return res
end

function AI_Influence.GovActBuildReport(res, needsDecision)
    local parts = {}
    if type(res) == "table" then
        for _, a in ipairs(res.applied or {}) do
            parts[#parts + 1] = "I " .. tostring(a.summary) .. "."
        end
        for _, pf in ipairs(res.pendingFunds or {}) do
            parts[#parts + 1] = "Submitted an allowance transfer of " .. tostring(pf.amount) .. " Cr for " .. tostring(pf.station) .. " (awaiting ledger confirmation)."
        end
        for _, pr in ipairs(res.proposals or {}) do
            parts[#parts + 1] = "Proposal: I " .. tostring(pr.summary) .. "."
        end
    end
    for _, nd in ipairs(type(needsDecision) == "table" and needsDecision or {}) do
        parts[#parts + 1] = "Needs your approval: " .. tostring(nd.text) .. "."
    end
    return table.concat(parts, " ")
end

-- #209 FIX #2 (SAYDO): reconcile governor say/report against actual station_actions receipts.
function AI_Influence.GovReconcileStationSay(say, reportTxt, actRes, needsDecision, orderCount)
    actRes = type(actRes) == "table" and actRes or {}
    local backed = {
        drones_auto = false,
        buy_ware = false,
        fund_station = #(actRes.pendingFunds or {}) > 0,
        propose_build = #(actRes.proposals or {}) > 0,
    }
    for _, a in ipairs(actRes.applied or {}) do
        if a.verb == "drones_auto" then backed.drones_auto = true end
        if a.verb == "buy_ware" then backed.buy_ware = true end
    end

    local function hasAny(lo, pats)
        for _, p in ipairs(pats) do
            if lo:find(p) then return true end
        end
        return false
    end

    local BUILD_OBJS = { "habitation", "habitat", "housing", "storage", "module", "build", "dock", "defen", "production" }
    local PROPOSE_VERBS = {
        "%f[%a]propos%a*",
        "%f[%a]submitt%a*%s+[%a%s]-proposal",
        "%f[%a]fil%a*%s+[%a%s]-proposal",
        "%f[%a]logg%a*%s+[%a%s]-proposal",
        "%f[%a]record%a*%s+[%a%s]-proposal",
    }
    local PROPOSE_NEGS = {
        "%f[%a]not%s+propos", "n't%s+propos", "%f[%a]cannot%s+propos", "%f[%a]unable%s+to%s+propos",
        "%f[%a]no%s+[%a%s]-proposal", "%f[%a]failed%s+to%s+propos", "%f[%a]without%s+propos", "%f[%a]never%s+propos",
    }
    local DRONE_VERBS = {
        "%f[%a]enabl%a*", "%f[%a]activat%a*",
        "%f[%a]turn%a*%s+on%s+[%w%-%s]-drone", "%f[%a]turn%a*%s+[%w%-%s]-auto",
        "%f[%a]switch%a*%s+[%w%-%s]-auto", "%f[%a]set%a*%s+[%w%-%s]-auto",
        "%f[%a]set%a*%s+[%w%-%s]-buy%s+its%s+own", "%f[%a]set%a*%s+[%w%-%s]-drone",
        "%f[%a]order%a*%s+[%w%-%s]-drone",
    }
    local DRONE_NEGS = {
        "%f[%a]not%s+enabl", "n't%s+enabl", "%f[%a]cannot%s+enabl", "%f[%a]unable%s+to%s+enabl",
        "%f[%a]not%s+set", "n't%s+set", "%f[%a]cannot%s+set",
        "%f[%a]already%s+on", "%f[%a]already%s+auto", "%f[%a]already%s+uses%s+auto",
        "%f[%a]failed%s+to%s+enabl", "%f[%a]failed%s+to%s+set",
        "do%s+not%s+call%s+drones_auto", "%f[%a]no%s+auto[%w%-]*%s*drone",
    }
    local BUY_OBJS = { "buy%s+offer", "buy%s+limit", "buy%s+order", "buy_ware" }
    local BUY_VERBS = {
        "%f[%a]open%a*", "%f[%a]enabl%a*", "%f[%a]set%a*", "%f[%a]rais%a*",
        "%f[%a]plac%a*", "%f[%a]creat%a*", "%f[%a]activat%a*", "buy_ware",
    }
    local BUY_NEGS = {
        "%f[%a]not%s+open", "n't%s+open", "%f[%a]cannot%s+open", "%f[%a]unable%s+to%s+open",
        "%f[%a]already%s+open", "%f[%a]no%s+buy%s+offer", "%f[%a]failed%s+to%s+open",
        "%f[%a]failed%s+to%s+set", "%f[%a]not%s+set", "n't%s+set",
    }
    local FUND_VERBS = {
        "%f[%a]transfer%a*%s+[%w,%s%-]-cr%f[%A]", "%f[%a]transfer%a*%s+[%w,%s%-]-credit", "%f[%a]transfer%a*%s+[%w,%s%-]-fund",
        "%f[%a]fund%a*%s+[%w%-%s]-station", "%f[%a]fund%a*%s+%l%l%l%-%d%d%d",
        "%f[%a]funded%f[%A]", "%f[%a]funding%s+%l%l%l%-%d%d%d", "%f[%a]funding%s+[%w%-%s]-station",
        "%f[%a]sent%s+[%w,%s%-]-cr%f[%A]", "%f[%a]sent%s+[%w,%s%-]-credit",
        "%f[%a]sending%s+[%w,%s%-]-credit", "%f[%a]sending%s+[%w,%s%-]-cr%f[%A]",
        "%f[%a]allocat%a*%s+[%w,%s%-]-credit", "%f[%a]allocat%a*%s+[%w,%s%-]-cr%f[%A]",
        "fund_station",
    }
    local FUND_NEGS = {
        "%f[%a]not%s+transfer", "n't%s+transfer", "%f[%a]cannot%s+transfer", "%f[%a]unable%s+to%s+transfer",
        "%f[%a]no%s+[%a%s]-transfer", "%f[%a]not%s+fund", "n't%s+fund", "%f[%a]cannot%s+fund",
        "%f[%a]unable%s+to%s+fund", "%f[%a]need%a*%s+[%a%s]-fund", "%f[%a]low%s+operating%s+fund",
        "%f[%a]failed%s+to%s+transfer", "%f[%a]failed%s+to%s+fund", "no%s+player%-purse%s+transfer",
        "%f[%a]request%a*%s+[%a%s]-fund", "%f[%a]ask%a*%s+[%a%s]-fund",
    }

    local function clauseUnbacked(clause)
        local lo = clause:lower()
        local hits = {}
        if not backed.propose_build and not hasAny(lo, PROPOSE_NEGS) then
            local direct = lo:find("propose_build", 1, true) or lo:find("build proposal", 1, true)
            if direct then
                hits[#hits + 1] = "propose_build"
            else
                local hasObj = false
                for _, ob in ipairs(BUILD_OBJS) do
                    if lo:find(ob, 1, true) then hasObj = true; break end
                end
                if hasObj and hasAny(lo, PROPOSE_VERBS) then
                    hits[#hits + 1] = "propose_build"
                end
            end
        end
        if not backed.drones_auto and not hasAny(lo, DRONE_NEGS) then
            if lo:find("drones_auto", 1, true) or (lo:find("drone", 1, true) and hasAny(lo, DRONE_VERBS)) then
                hits[#hits + 1] = "drones_auto"
            end
        end
        if not backed.buy_ware and not hasAny(lo, BUY_NEGS) then
            if hasAny(lo, BUY_OBJS) and hasAny(lo, BUY_VERBS) then
                hits[#hits + 1] = "buy_ware"
            end
        end
        if not backed.fund_station and not hasAny(lo, FUND_NEGS) then
            if hasAny(lo, FUND_VERBS) then
                hits[#hits + 1] = "fund_station"
            end
        end
        return hits
    end

    local function splitClauses(txt)
        local out = {}
        local s = tostring(txt or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
        local n, i, start = #s, 1, 1
        while i <= n do
            local ch = s:sub(i, i)
            if ch == "\n" or ch == ";" or ch == "!" or ch == "?" or ch == "." then
                local isDot = (ch == ".")
                local prevD = (i > 1) and s:sub(i - 1, i - 1):match("%d")
                local nextD = (i < n) and s:sub(i + 1, i + 1):match("%d")
                if isDot and prevD and nextD then
                    i = i + 1
                else
                    local j = i
                    while j < n and s:sub(j + 1, j + 1):match("[%.%!%?;]") do j = j + 1 end
                    local piece = s:sub(start, j):match("^%s*(.-)%s*$")
                    if piece and piece ~= "" then out[#out + 1] = piece end
                    i = j + 1
                    start = i
                end
            else
                i = i + 1
            end
        end
        if start <= n then
            local tail = s:sub(start, n):match("^%s*(.-)%s*$")
            if tail and tail ~= "" then out[#out + 1] = tail end
        end
        return out
    end

    local unbackedSeen, unbacked = {}, {}
    local function addUnbacked(hits)
        for _, v in ipairs(hits) do
            if not unbackedSeen[v] then
                unbackedSeen[v] = true
                unbacked[#unbacked + 1] = v
            end
        end
    end

    local function cleanField(raw)
        local orig = tostring(raw or "")
        if orig == "" then return "", false end
        local kept, changed = {}, false
        for _, cl in ipairs(splitClauses(orig)) do
            local hits = clauseUnbacked(cl)
            if #hits > 0 then
                addUnbacked(hits)
                changed = true
            else
                kept[#kept + 1] = cl
            end
        end
        if not changed then return orig, false end
        return table.concat(kept, " "), true
    end

    local cleanSay, sayChanged = cleanField(say)
    local cleanReport, _ = cleanField(reportTxt)
    if sayChanged and cleanSay == "" then
        local factSummary = AI_Influence.GovActBuildReport(actRes, needsDecision)
        local nOrd = tonumber(orderCount) or 0
        if factSummary ~= "" then
            cleanSay = factSummary
        elseif nOrd > 0 then
            cleanSay = "Dispatched " .. tostring(nOrd) .. " ship order" .. (nOrd == 1 and "" or "s") .. "."
        else
            cleanSay = "Reviewed stations; no station actions executed."
        end
    end
    table.sort(unbacked)
    return cleanSay, cleanReport, unbacked
end

-- GEMINI #194 SPEC-GOVERNOR-PROSPECT-1: state + say=do + lifecycle receipts for governor prospecting.
AI_Influence._govProspect = AI_Influence._govProspect or {}
AI_Influence._govProspectLast = AI_Influence._govProspectLast or {}
AI_Influence._govProspectLogged = AI_Influence._govProspectLogged or {}
AI_Influence._govProspectSeq = AI_Influence._govProspectSeq or 0

function AI_Influence.GovReconcileProspectSay(say, reportTxt, dispatchedProspects, droppedProspectReasons)
    local disp = type(dispatchedProspects) == "table" and dispatchedProspects or {}
    local drops = type(droppedProspectReasons) == "table" and droppedProspectReasons or {}
    local hasDisp = (#disp > 0)

    local DISP_PATS = {
        "%f[%a]prospect%a*",
        "%f[%a]deploy%a*%s+[%a%s%-]-probe",
        "resource%s+probe",
        "%f[%a]scout%a*%s+[%a%s%-]-resource",
        "%f[%a]survey%a*%s+[%a%s%-]-sector",
        "%f[%a]survey%a*%s+[%a%s%-]-asteroid",
        "%f[%a]survey%a*%s+[%a%s%-]-mineral",
    }
    local FIND_PATS = {
        "%f[%a]found%s+[%a%s%-]-yield",
        "%f[%a]found%s+[%a%s%-]-ore",
        "%f[%a]found%s+[%a%s%-]-silicon",
        "%f[%a]found%s+[%a%s%-]-ice",
        "%f[%a]found%s+[%a%s%-]-hydrogen",
        "%f[%a]found%s+[%a%s%-]-methane",
        "%f[%a]found%s+[%a%s%-]-helium",
        "%f[%a]found%s+[%a%s%-]-nividium",
        "%f[%a]found%s+[%a%s%-]-resource",
        "%f[%a]found%s+[%a%s%-]-deposit",
        "%f[%a]discover%a*%s+[%a%s%-]-resource",
        "%f[%a]discover%a*%s+[%a%s%-]-deposit",
        "%f[%a]discover%a*%s+[%a%s%-]-yield",
        "%f[%a]located%s+[%a%s%-]-rich",
        "%f[%a]high%s+yield",
        "%f[%a]rich%s+deposit",
        "%f[%a]prospect%a*%s+found",
        "%f[%a]prospect%a*%s+succeed",
        "%f[%a]prospect%a*%s+complete",
        "confirmed%s+[%a%s%-]-yield",
    }
    local NEG_PATS = {
        "%f[%a]not%s+prospect",
        "n't%s+prospect",
        "%f[%a]cannot%s+prospect",
        "%f[%a]unable%s+to%s+prospect",
        "%f[%a]refus%a*%s+[%a%s%-]-prospect",
        "%f[%a]no%s+[%a%s%-]-probe",
        "without%s+[%a%s%-]-probe",
        "%f[%a]never%s+prospect",
        "prospecting%s+is%s+off",
        "awaiting%s+[%a%s%-]-result",
        "%f[%a]not%s+deploy",
        "%f[%a]prospect%s+refused",
    }
    local function hasAny(lo, pats)
        for _, p in ipairs(pats) do
            if lo:find(p) then return true end
        end
        return false
    end
    local function splitClauses(txt)
        local out = {}
        local s = tostring(txt or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
        local n, i, start = #s, 1, 1
        while i <= n do
            local ch = s:sub(i, i)
            if ch == "\n" or ch == ";" or ch == "!" or ch == "?" or ch == "." then
                local isDot = (ch == ".")
                local prevD = (i > 1) and s:sub(i - 1, i - 1):match("%d")
                local nextD = (i < n) and s:sub(i + 1, i + 1):match("%d")
                if isDot and prevD and nextD then
                    i = i + 1
                else
                    local j = i
                    while j < n and s:sub(j + 1, j + 1):match("[%.%!%?;]") do j = j + 1 end
                    local piece = s:sub(start, j):match("^%s*(.-)%s*$")
                    if piece and piece ~= "" then out[#out + 1] = piece end
                    i = j + 1
                    start = i
                end
            else
                i = i + 1
            end
        end
        if start <= n then
            local tail = s:sub(start, n):match("^%s*(.-)%s*$")
            if tail and tail ~= "" then out[#out + 1] = tail end
        end
        return out
    end

    local dispLines = {}
    for _, o in ipairs(disp) do
        local who = tostring(o.who or "ship")
        local sec = tostring(o.sector or "")
        dispLines[#dispLines + 1] = "Dispatched " .. who .. " to prospect"
            .. (sec ~= "" and (" in " .. sec) or "") .. "; awaiting results."
    end
    local dispSummary = table.concat(dispLines, " ")
    local refSummary = (#drops > 0) and ("Prospect refused: " .. table.concat(drops, "; ") .. ".") or ""
    local flags, seenFlag = {}, {}
    local function addFlag(k)
        if not seenFlag[k] then
            seenFlag[k] = true
            flags[#flags + 1] = k
        end
    end

    local function cleanField(raw)
        local orig = tostring(raw or "")
        if orig == "" then return "", false end
        local kept, changed, replacedFind = {}, false, false
        for _, cl in ipairs(splitClauses(orig)) do
            local lo = cl:lower()
            if hasAny(lo, NEG_PATS) then
                kept[#kept + 1] = cl
            elseif not hasDisp and (hasAny(lo, DISP_PATS) or hasAny(lo, FIND_PATS)) then
                addFlag("unbacked_prospect")
                changed = true
            elseif hasDisp and hasAny(lo, FIND_PATS) then
                addFlag("premature_find")
                changed = true
                if not replacedFind and dispSummary ~= "" then
                    kept[#kept + 1] = dispSummary
                    replacedFind = true
                end
            else
                kept[#kept + 1] = cl
            end
        end
        if not changed then return orig, false end
        return table.concat(kept, " "), true
    end

    local cleanSay, sayChanged = cleanField(say)
    local cleanReport, repChanged = cleanField(reportTxt)
    if not hasDisp and #drops > 0 and (sayChanged or repChanged) then
        if cleanSay == "" then
            cleanSay = refSummary
        elseif not cleanSay:lower():find("prospect", 1, true) then
            cleanSay = cleanSay .. " " .. refSummary
        end
        if repChanged then
            if cleanReport == "" then cleanReport = refSummary
            elseif not cleanReport:lower():find("prospect", 1, true) then cleanReport = cleanReport .. " " .. refSummary end
        end
    elseif hasDisp and sayChanged and cleanSay == "" then
        cleanSay = dispSummary
    end
    table.sort(flags)
    return cleanSay, cleanReport, flags
end

function AI_Influence.GovProspectEvent(_, raw)
    local p = (type(raw) == "table") and raw or parse(raw)
    local state = tostring(p.state or ""):lower()
    if state == "" then return false end
    local gid = tostring(p.gid or "")
    local govTitle = AI_Influence.GovTitle(p.gov)
    local govSender = AI_Influence.GovSender(p.gov)
    local ship = tostring(p.ship or "")
    local shipname = tostring(p.shipname or "")
    local sec = (tostring(p.sec or "") ~= "") and tostring(p.sec) or "governed space"
    local wares = tostring(p.wares or "")
    local probes = tonumber(p.probes) or 0
    local dropped = tonumber(p.dropped) or 0
    local found = tostring(p.found or "")
    local reason = tostring(p.reason or "")
    local capmin = tonumber(p.capmin) or 45
    local ts = math.floor(now())
    local shipTxt = (shipname ~= "" and ship ~= "") and (shipname .. " (" .. ship .. ")")
        or (ship ~= "" and ship or (shipname ~= "" and shipname or "mining ship"))

    AI_Influence._govProspect = AI_Influence._govProspect or {}
    AI_Influence._govProspectLast = AI_Influence._govProspectLast or {}
    AI_Influence._govProspectLogged = AI_Influence._govProspectLogged or {}
    if gid ~= "" and not AI_Influence._govProspect[gid] then AI_Influence._govProspect[gid] = {} end

    local line = ""
    if state == "dispatched" or state == "running" then
        if gid ~= "" and ship ~= "" then
            AI_Influence._govProspect[gid][ship] = {
                state = state, sec = sec, wares = wares, probes = probes, shipname = shipname, gov = govSender, t = ts,
            }
        end
        if state == "dispatched" then
            line = govTitle .. " dispatched " .. shipTxt .. " to prospect in " .. sec
                .. " (dispatched; " .. tostring(math.floor(probes)) .. " probe(s) aboard, " .. tostring(math.floor(capmin)) .. " min cap)."
            if gid ~= "" and ship ~= "" then AI_Influence._govProspectLogged[gid .. ":" .. ship] = now() end
        else
            line = shipTxt .. " is running Prospect in " .. sec .. "."
        end
    else
        if gid ~= "" and ship ~= "" and AI_Influence._govProspect[gid] then
            AI_Influence._govProspect[gid][ship] = nil
        end
        if state == "finished" then
            if reason == "timeout" and dropped == 0 then
                local detail = (found ~= "") and found or "stopped at the 45-minute cap; no ore spot good enough to probe was found"
                line = govTitle .. ": " .. shipTxt .. " prospecting in " .. sec .. " " .. detail .. "."
            else
                local detail = (found ~= "") and found or ("completed (" .. tostring(math.floor(dropped)) .. " probe(s) deployed)")
                line = govTitle .. ": " .. shipTxt .. " finished prospecting in " .. sec .. " - " .. detail .. "."
            end
        elseif state == "refused" then
            line = govTitle .. ": prospect refused for " .. shipTxt .. " in " .. sec
                .. " - " .. (reason ~= "" and reason or "requirements not met") .. "."
        elseif state == "cancelled" then
            line = govTitle .. ": " .. shipTxt .. " prospecting in " .. sec
                .. " cancelled (" .. (reason ~= "" and reason or "countermanded")
                .. "; " .. tostring(math.floor(dropped)) .. " probe(s) deployed)."
        elseif state == "invalidated" then
            line = govTitle .. ": " .. shipTxt .. " was lost while prospecting in " .. sec .. "."
        else
            return false
        end
    end

    if gid ~= "" then
        local hist = AI_Influence._govProspectLast[gid] or {}
        hist[#hist + 1] = { state = state, ship = ship, sec = sec, line = line, t = ts }
        while #hist > 8 do table.remove(hist, 1) end
        AI_Influence._govProspectLast[gid] = hist
    end
    log("PROSPECT " .. state .. " gid=" .. gid .. " ship=" .. ship .. ": " .. line)

    if state ~= "running" then
        AI_Influence._govProspectSeq = (AI_Influence._govProspectSeq or 0) + 1
        local rkey = (tostring(p.key or "") ~= "") and tostring(p.key)
            or ("govprospect:" .. state .. ":" .. gid .. ":" .. ship .. ":" .. tostring(ts) .. ":" .. tostring(AI_Influence._govProspectSeq))
        AI_Influence.GovLogRecord(line, rkey, ts)
        if gid ~= "" and AI_Influence.EmitUi then
            local lbTitle = (state == "refused") and ("Governor Prospecting Refused - " .. ship)
                or ("Governor Prospecting - " .. ship)
            pcall(AI_Influence.EmitUi, "gov_act_log", { gid = gid, title = lbTitle, text = line })
        end
    end
    if state == "finished" and (tonumber(AI_Influence.GOV_REPORT.MODE) or 2) >= 2 and AddUITriggeredEvent then
        pcall(function()
            AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = "GOVERNOR - " .. govSender .. " (" .. sec .. ")",
                body = line, sender = govSender, priority = "normal", cmdid = "",
            })
        end)
    end
    return true
end

function AI_Influence.GovActFundDone(_, raw)
    local p = parse(raw)
    local gid = tostring(p.gid or "")
    local st = tostring(p.st or "")
    local tx = tostring(p.tx or "")
    local day = tonumber(p.day)
    local spent = tonumber(p.spent)
    local cap = tonumber(p.cap)
    if gid ~= "" and day ~= nil then
        local dNum = math.floor(day)
        if type(AI_Influence._govMdClock) ~= "table" or math.floor(math.max(0, tonumber(AI_Influence._govMdClock.md) or 0) / 86400) < dNum then
            AI_Influence._govMdClock = { md = dNum * 86400, rt = now() }
        end
        AI_Influence._govAllow = AI_Influence._govAllow or {}
        AI_Influence._govAllow[gid] = {
            day = dNum,
            spent = math.max(0, math.floor(spent or 0)),
            cap = math.max(0, math.floor(cap or AI_Influence.GovActDayCap())),
        }
    end
    local pend = (tx ~= "" and AI_Influence._govActPend) and AI_Influence._govActPend[tx] or nil
    if tx ~= "" and AI_Influence._govActPend then AI_Influence._govActPend[tx] = nil end
    if p.ok == "1" then
        local sent = math.floor(tonumber(p.sent) or 0)
        local gov = AI_Influence.GovSender(pend and pend.gov)
        local sum = "transferred " .. tostring(sent) .. " Cr from your account to " .. st .. " within daily allowance (" .. tostring(spent or sent) .. "/" .. tostring(cap or AI_Influence.GovActDayCap()) .. " Cr)"
        if gid ~= "" then
            appendActLog(gid, { verb = "fund_station", station = st, amount = sent, detail = sum, at = math.floor(now()) })
        end
        AI_Influence.GovLogRecord(gov .. " " .. sum .. ".", "govfund:" .. (tx ~= "" and tx or (gid .. ":" .. st .. ":" .. tostring(math.floor(now())))), now())
        if AI_Influence.EmitUi and gid ~= "" then
            pcall(AI_Influence.EmitUi, "gov_act_log", { gid = gid, title = "Governor Allowance - " .. st, text = gov .. " " .. sum .. "." })
        end
        AI_Influence._steward = nil
        log("GOV ACT FUND OK gid=" .. gid .. " st=" .. st .. " sent=" .. tostring(sent))
    else
        log("GOV ACT FUND REFUSED gid=" .. gid .. " st=" .. st .. " why=" .. tostring(p.why or "unknown"))
    end
end

function AI_Influence.GovActProposals(gid)
    gid = tostring(gid or "")
    local src = (gid ~= "" and AI_Influence._govProposals) and AI_Influence._govProposals[gid] or nil
    local out = {}
    for _, x in ipairs(type(src) == "table" and src or {}) do
        out[#out + 1] = { station = x.station, module = x.module, at = x.at, text = x.text }
    end
    return out
end

function AI_Influence.GovActSummary(gid)
    gid = tostring(gid or "")
    local j = AI_Influence.JournalStatus and AI_Influence.JournalStatus()
    local branch = (type(j) == "table" and tostring(j.branch or "")) or ""
    if branch:match("^[1-9]%d*$") and AI_Influence._govAllowSyncedBranch ~= branch and AI_Influence._govAllowSyncAsk ~= branch then
        AI_Influence._govAllowSyncAsk = branch
        AI_Influence.GovActRequestSync()
    end
    local allow = AI_Influence.GovActAllowance(gid)
    local acts = (gid ~= "" and AI_Influence._govActLog) and AI_Influence._govActLog[gid] or {}
    local recent = {}
    for i = math.max(1, #acts - 4), #acts do
        if acts[i] then recent[#recent + 1] = acts[i].detail end
    end
    return {
        mode = AI_Influence.GovActMode(),
        allowance = allow,
        proposals = AI_Influence.GovActProposals(gid),
        recent = recent,
    }
end

function AI_Influence.GovActConversationBlock(token, ctx)
    if type(ctx) ~= "table" or (ctx.npc_role or ctx.role) ~= "manager" or ctx.real_facid ~= "player" then return "" end
    local scope = ctx._govStationScope
    local gid = (type(scope) == "table" and tostring(scope.station or "")) or ""
    if gid == "" and type(token) == "string" and token ~= "" and AI_Influence._govBySeed then
        local seed = token:match("^npc(.+)$")
        if seed then
            local rec = AI_Influence._govBySeed[seed:gsub("^m", "-")]
            if type(rec) == "table" and rec.gid then gid = tostring(rec.gid) end
        end
    end
    if gid == "" then return "" end
    local sum = AI_Influence.GovActSummary(gid)
    if #sum.proposals == 0 and #sum.recent == 0 then return "" end
    local lines = {}
    if #sum.recent > 0 then
        lines[#lines + 1] = "RECENT STATION CARE YOU EXECUTED: " .. table.concat(sum.recent, "; ") .. "."
    end
    if #sum.proposals > 0 then
        local ps = {}
        for _, p in ipairs(sum.proposals) do ps[#ps + 1] = p.station .. " (" .. p.module .. ")" end
        lines[#lines + 1] = "OPEN BUILD PROPOSALS AWAITING COMMANDER DECISION: " .. table.concat(ps, "; ") .. "."
    end
    if AI_Influence.GovActMode() >= 2 then
        lines[#lines + 1] = "Daily station allowance remaining today: " .. tostring(sum.allowance.remaining) .. " / " .. tostring(sum.allowance.cap) .. " Cr."
    end
    return "\n" .. table.concat(lines, " ")
end

function AI_Influence.GovStationNeeds(f, pic)
    local mode = AI_Influence.GovActMode()
    local gid = tostring(type(f) == "table" and f.govid or "")
    local allow = AI_Influence.GovActAllowance(gid, type(f) == "table" and f.mdnow or nil)
    local eng = actEngine()
    local hints, actionable = {}, {}
    local seenKey = {}
    local function addNeed(key)
        key = tostring(key or ""):gsub("[|%c=]", "_")
        if key ~= "" and not seenKey[key] then
            seenKey[key] = true
            actionable[#actionable + 1] = key
        end
    end
    local propSet = {}
    local pList = (gid ~= "" and AI_Influence._govProposals) and AI_Influence._govProposals[gid] or nil
    for _, pr in ipairs(type(pList) == "table" and pList or {}) do
        propSet[tostring(pr.station or "") .. ":" .. tostring(pr.module or "")] = true
    end
    local fitMode = AI_Influence.GOVFIT and tonumber(AI_Influence.GOVFIT.mode) or 1
    local fitLabel = (fitMode == 2) and "auto-fitting ON"
        or ((fitMode == 0) and "auto-fitting OFF" or "auto-fitting ASK FIRST")

    if type(pic) == "table" and pic.available == true and (tonumber(pic.total) or 0) > 0 then
        for _, r in ipairs(type(pic.rows) == "table" and pic.rows or {}) do
            local stId = tostring(r.id or r.idc or "")
            local hasAcct = false
            for _, x in ipairs(type(r.issues) == "table" and r.issues or {}) do
                if tostring(x.code or "") == "acct" then hasAcct = true; break end
            end
            for _, x in ipairs(type(r.issues) == "table" and r.issues or {}) do
                local code = tostring(x.code or "")
                if code == "drones" then
                    local id64 = nil
                    if eng.stationId then id64 = eng.stationId(stId) end
                    local manual = nil
                    if id64 and eng.isSupplyManual then manual = eng.isSupplyManual(id64) end
                    if manual == false then
                        local onOrder, money = nil, nil
                        if id64 and eng.dronesOnOrder then onOrder = eng.dronesOnOrder(id64) end
                        if id64 and eng.stationMoney then money = eng.stationMoney(id64) end
                        if onOrder and onOrder > 0 then
                            hints[#hints + 1] = stId .. " automatic cargo-drone supply is ALREADY ON ("
                                .. tostring(math.floor(onOrder)) .. " drones on order; do NOT call drones_auto)"
                        elseif mode >= 2 and allow.remaining > 0 and (hasAcct or money == nil or money < 100000) then
                            if not hasAcct then
                                addNeed("drones_fund:" .. stId)
                                local mTxt = (money ~= nil) and ("; account " .. tostring(math.floor(money)) .. " Cr") or ""
                                hints[#hints + 1] = stId .. " missing cargo drones with automatic supply ALREADY ON (do NOT call drones_auto; "
                                    .. fitLabel .. mTxt .. ") -> consider funding via {\"verb\":\"fund_station\",\"station\":\""
                                    .. stId .. "\",\"amount\":<" .. tostring(allow.remaining) .. " max>}"
                            else
                                hints[#hints + 1] = stId .. " missing cargo drones with automatic supply ALREADY ON (do NOT call drones_auto; "
                                    .. fitLabel .. "; fund station account first)"
                            end
                        else
                            local mTxt = (money ~= nil) and ("; account " .. tostring(math.floor(money)) .. " Cr") or ""
                            local askTxt = (fitMode == 1) and "; notify commander in \"report\" if auto-fitting or funds are needed"
                                or "; supply cannot be changed by governor"
                            hints[#hints + 1] = stId .. " missing cargo drones with automatic supply ALREADY ON (do NOT call drones_auto; "
                                .. fitLabel .. mTxt .. askTxt .. ")"
                        end
                    else
                        addNeed("drones_auto:" .. stId)
                        hints[#hints + 1] = stId .. " missing cargo drones -> {\"verb\":\"drones_auto\",\"station\":\"" .. stId .. "\"}"
                    end
                elseif code == "short" or code == "stalled" then
                    local wList, anyHandled, openNeeded = {}, false, false
                    local wares = eng.limitWares and eng.limitWares(stId) or nil
                    if type(wares) == "table" then
                        local id64 = eng.stationId and eng.stationId(stId) or nil
                        local wKeys = {}
                        for wid in pairs(wares) do wKeys[#wKeys + 1] = tostring(wid) end
                        table.sort(wKeys)
                        for _, wid in ipairs(wKeys) do
                            local winfo = wares[wid]
                            if type(winfo) == "table" and winfo.handled and (tonumber(winfo.plimit) or 0) > 0 then
                                anyHandled = true
                                local plim = math.floor(tonumber(winfo.plimit) or 0)
                                local wLabel = (type(winfo["name"]) == "string" and winfo["name"] ~= "") and winfo["name"] or wid
                                local isCand = tostring(x.text or ""):lower():find(wLabel:lower(), 1, true) or winfo.buyable ~= true
                                if isCand then wList[#wList + 1] = wid end
                                if winfo.buyable ~= true then
                                    openNeeded = true
                                elseif isCand then
                                    local curLim = (id64 and eng.getBuyLimit) and eng.getBuyLimit(id64, wid) or nil
                                    if curLim == nil or curLim < plim then openNeeded = true end
                                end
                            end
                        end
                    end
                    local wHint = (#wList > 0) and wList[1] or "<ware id>"
                    if wares == nil or not anyHandled or openNeeded then
                        if wares == nil or #wList > 0 or not anyHandled then
                            addNeed("buy_ware:" .. stId .. ":" .. wHint)
                        end
                        hints[#hints + 1] = stId .. " supply/input shortage (" .. tostring(x.text) .. ") -> {\"verb\":\"buy_ware\",\"station\":\"" .. stId .. "\",\"ware\":\"" .. wHint .. "\"}"
                    else
                        hints[#hints + 1] = stId .. " supply/input shortage (" .. tostring(x.text) .. "; buy offers already open at storage limit)"
                    end
                elseif code == "acct" then
                    if mode >= 2 and allow.remaining > 0 then
                        addNeed("fund_station:" .. stId)
                        hints[#hints + 1] = stId .. " low operating funds -> {\"verb\":\"fund_station\",\"station\":\"" .. stId .. "\",\"amount\":<" .. tostring(allow.remaining) .. " max>}"
                    else
                        hints[#hints + 1] = stId .. " low operating funds (over allowance / requires commander decision in \"report\")"
                    end
                elseif code == "storage" then
                    if not propSet[stId .. ":storage"] then
                        addNeed("propose_build:" .. stId .. ":storage")
                        hints[#hints + 1] = stId .. " lacks storage -> {\"verb\":\"propose_build\",\"station\":\"" .. stId .. "\",\"module\":\"storage\"}"
                    else
                        hints[#hints + 1] = stId .. " lacks storage (already proposed - awaiting commander build plan)"
                    end
                end
            end
        end
    end
    table.sort(actionable)
    return table.concat(actionable, ";"), hints, actionable
end

function AI_Influence.GovStationCareDue(f, pic)
    if AI_Influence.GovActMode() < 1 then return false, "", "station care off" end
    if AI_Influence._tuneLoaded == false then return false, "", "tune not loaded" end
    if AI_Influence.StewardOn and AI_Influence.StewardOn() ~= true then return false, "", "station watch off" end
    if type(pic) ~= "table" or pic.available ~= true or (tonumber(pic.total) or 0) == 0 then
        return false, "", "no stations"
    end
    f = type(f) == "table" and f or {}
    local gid = tostring(f.govid or "")
    local careFp, _, actionable = AI_Influence.GovStationNeeds(f, pic)
    if #actionable == 0 then return false, careFp, "no actionable need" end

    local cur = (gid ~= "" and AI_Influence._govCare) and AI_Influence._govCare[gid] or nil
    local fbr = tostring(f.revbranch or "")
    if type(cur) == "table" and fbr ~= "" and tostring(cur.branch or "") ~= "" and tostring(cur.branch or "") ~= fbr then
        cur = nil
    end
    local cooldown = tonumber(AI_Influence.GOV_ACT and AI_Influence.GOV_ACT.careCooldown)
    if cooldown == nil or cooldown ~= cooldown or cooldown < 0 then
        cooldown = (AI_Influence.GOV_REPORT and tonumber(AI_Influence.GOV_REPORT.ROUTINE)) or 3600
    end
    if type(cur) == "table" and tostring(cur.fp or "") == careFp then
        local mdNow = tonumber(f.mdnow)
        local mdAt = tonumber(cur.mdAt)
        if mdNow and mdAt and mdNow < mdAt then
            return false, careFp, "care cooldown"
        end
        local mdElapsed = (mdNow and mdAt and mdNow >= mdAt) and (mdNow - mdAt) or nil
        local rtNow = now()
        local rtElapsed = (tonumber(cur.t) and rtNow >= tonumber(cur.t)) and (rtNow - tonumber(cur.t)) or nil
        local elapsed = nil
        if mdElapsed ~= nil and rtElapsed ~= nil then
            elapsed = math.max(mdElapsed, rtElapsed)
        else
            elapsed = mdElapsed or rtElapsed
        end
        if elapsed == nil or elapsed < cooldown then
            return false, careFp, "care cooldown"
        end
    end
    return true, careFp, "due"
end

function AI_Influence.GovStationCarePrompt(f, pic)
    local mode = AI_Influence.GovActMode()
    if mode <= 0 or type(pic) ~= "table" or pic.available ~= true or (tonumber(pic.total) or 0) == 0 then return nil end
    local gid = tostring(type(f) == "table" and f.govid or "")
    local allow = AI_Influence.GovActAllowance(gid, type(f) == "table" and f.mdnow or nil)
    local _, hints = AI_Influence.GovStationNeeds(f, pic)
    local capN = AI_Influence.GOV_MAX_PER_REVIEW or MAX_PER_REVIEW

    local authTxt = (mode >= 2)
        and ("STATION CARE + ALLOWANCE (" .. tostring(allow.remaining) .. " / " .. tostring(allow.cap) .. " Cr allowance left today)")
        or "STATION CARE (station accounts only; no player-purse transfer authority)"
    local lines = {
        "\n\n" .. authTxt .. ": Act on your stations' problems FIRST instead of re-sending letters. "
            .. "Put up to " .. tostring(capN) .. " actions in \"station_actions\": "
            .. "drones_auto (enables automatic cargo-drone supply from the station's own budget when still manual), "
            .. "buy_ware (opens a buy offer + storage-capped buy limit for a needed ware), "
            .. ((mode >= 2) and "fund_station (transfers Cr from commander account within today's remaining allowance), " or "")
            .. "propose_build (proposes storage or other needed module construction for a real station fault; never for a Notes-only line).",
    }
    if #hints > 0 then
        local cappedHints = {}
        for idx = 1, math.min(#hints, 6) do cappedHints[idx] = hints[idx] end
        lines[#lines + 1] = "MATCHED STATION FIXES: " .. table.concat(cappedHints, "; ") .. "."
    else
        lines[#lines + 1] = "No new station fault requires action right now; leave \"station_actions\" empty and leave \"report\" empty unless something changed."
    end
    lines[#lines + 1] = "JSON extension when acting on stations: \"station_actions\":[{\"verb\":\"drones_auto|buy_ware"
        .. ((mode >= 2) and "|fund_station" or "") .. "|propose_build\",\"station\":\"<station ID>\","
        .. "\"ware\":\"<ware id for buy_ware>\""
        .. ((mode >= 2) and ",\"amount\":<Cr for fund_station>" or "")
        .. ",\"module\":\"<storage|habitation for propose_build>\"}]. "
        .. "In both \"say\" and \"report\", mention ONLY actions you actually emit in \"station_actions\" or \"orders\"; leave \"report\" empty if nothing changed and you took no action."
    return table.concat(lines, " ")
end

local function onGovReview(_, params)
    local f = parse(params)
    local gid = tostring(f.govid or "")
    if gid == "" then return end
    AI_Influence.GovHydrateStamp(gid, f)
    AI_Influence.GovStationConfig(false)
    AI_Influence.GovActConfig(false)
    AI_Influence._govBySeed = AI_Influence._govBySeed or {}
    if tostring(f.govseed or "") ~= "" then
        AI_Influence._govBySeed[tostring(f.govseed)] = { gid = gid, gov = tostring(f.gov or ""), station = tostring(f.station or ""), sectors = AI_Influence.GovSectorList(f.sectors) }
    end
    if AI_Influence.GovShipProbeYards and AI_Influence.GovShipMode and AI_Influence.GovShipMode() > 0 then
        pcall(AI_Influence.GovShipProbeYards, gid)
    end
    if AI_Influence.GovFitAuto then pcall(AI_Influence.GovFitAuto, gid, f) end   -- CLAUDE (Gemini offline) GOV 6 slice 2: ON - his own drone orders, read back
    if AI_Influence.GovSeatAuto then pcall(AI_Influence.GovSeatAuto, gid, f) end   -- GEMINI GOV 7 slice 2: ON - his own captain seatings, read back
    -- A later engine review may replace the governor or change what is his to task.
    -- Keep this identity separate from the model's decision and the temporary card read.
    local binding = table.concat({ tostring(f.govseed or ""), tostring(f.sectors or ""),
        tostring(f.mandate or ""), tostring(f.roster or "") }, "\0")
    local pending = AI_Influence._govBusy[gid]
    if type(pending) == "table" and (pending.binding ~= binding or
        (pending.reading and memoryClock() - pending.at > 30)) then
        if pending.reading then
            abandonMemory(gid, pending, "waiting card superseded or expired")
        else
            AI_Influence._govBusy[gid] = nil
            log("GOVREVIEW " .. gid .. " pending reply superseded - its spent call is not refunded")
        end
    end
    if AI_Influence._govBusy[gid] then return end
    -- GOV-Q1 a request-only review (he has no ships, hostiles are in his sectors): the model is asked only when a request is
    -- due (GovRequestDue's window after his last), so at most one call a window per governor
    if tostring(f.reqonly or "") ~= "1" and tostring(f.stationonly or "") ~= "1" then
        pcall(AI_Influence.PostureEmit, f)   -- #559 engine observation, independent of model admission
    end
    local scope, scopeWhy = AI_Influence.GovReviewScope(f,
        AI_Influence.TuneGet and AI_Influence.TuneGet("e_govAskNoShips"))
    local stationPic = AI_Influence.GovStationRead(gid, f.sectors) or false
    local stationDue, _, stationWhy = AI_Influence.GovStationDue(f, stationPic)
    if stationWhy == "pending" then AI_Influence.GovStationRetry(f) end
    local careDue, careFp, careWhy = AI_Influence.GovStationCareDue(f, stationPic)
    local wantStation = stationDue or careDue
    local stationonly = tostring(f.stationonly or "") == "1" or (scope == "quiet" and wantStation)
    if stationonly and not wantStation then log("GOVREVIEW " .. gid .. " station watch quiet: " .. tostring(stationWhy) .. " / " .. tostring(careWhy)); return end
    if scope == "quiet" and not stationonly then
        log("GOVREVIEW " .. gid .. " not called - " .. tostring(scopeWhy))
        return
    end
    if stationonly then f.stationonly, f.reqonly, f.idle = "1", "", "0" end
    f._stationReportDue = stationDue
    f._stationCareDue = careDue
    f._stationCareFp = careFp
    local reqonly = not stationonly and scope == "request-only"
    if reqonly then
        if tostring(f.reqonly or "") ~= "1" then log("GOVREVIEW " .. gid .. " military-only roster - security review only") end
        f.reqonly, f.idle = "1", "0"
        local last = AI_Influence._govRequested[gid]
        if type(last) == "table" and now() - (tonumber(last.t) or 0) < AI_Influence.GOV_REQUEST.ANY then
            if wantStation then
                stationonly, reqonly = true, false
                f.stationonly, f.reqonly, f.idle = "1", "", "0"
            else
                log("GOVREVIEW " .. gid .. " request-only (no ships) held - he asked military command recently; no call")
                return
            end
        end
    end
    local ticket=AI_Influence.LlmAllow and AI_Influence.LlmAllow("governors",{what=gid,max_tokens=700}) or {}
    if ticket.held then
        if AI_Influence.HealthNote then AI_Influence.HealthNote("economic","governor","budget held") end
        log("GOVREVIEW "..gid.." held - nothing changes");return
    end
    local run = { reading = true, seed = tostring(f.govseed or ""), binding = binding, at = memoryClock(), ticket = ticket }
    AI_Influence._govBusy[gid] = run
    local sectors = AI_Influence.GovSectorList(f.sectors)
    -- #531f the receipts MD read from the save win; this session's memory fills in when the save has none
    local q = AI_Influence._govOutc[gid]
    if tostring(f.outc or "") == "" then f.outc = (q and #q > 0) and table.concat(q, "; ") or "" end
    local names = { f.station }
    for _, sec in ipairs(sectors or {}) do names[#names + 1] = sec end
    local function continueReview(memory)
    local ok, err = pcall(function()
    if AI_Influence._govBusy[gid] ~= run then return end
    if memoryClock() - run.at > 30 then
        abandonMemory(gid, run, "card response expired")
        return
    end
    run.reading = false
    f._govMemory = memory
    local sys = AI_Influence.GovPrompt(f, stationPic)
    AI_Influence.GovPromptDump(gid, sys)   -- FULL diagnostic only; the same already-built briefing
    if AI_Influence.MemoryProbe then   -- diagnostic stays after composition; current-turn report read is independent
        pcall(function() AI_Influence.MemoryProbe("governor", f.govseed, tostring(f.gov or gid), names) end)
    end
    log("GOVREVIEW -> " .. tostring(f.gov) .. " (" .. gid .. ")" .. ((f.urgent and f.urgent ~= "") and (" URGENT: " .. f.urgent) or "") .. " sectors=" .. tostring(f.sectors) .. " ships=" .. tostring(f.n)
        .. " idle=" .. tostring(f.idle) .. " hostiles=" .. tostring(f.hostn) .. " prompt=" .. #sys .. " chars" .. (reqonly and " REQUEST-ONLY (no ships)" or ""))
    AI_Influence.SendDirect({ { role = "system", content = sys } },
        { bg = true, max_tokens = 700, response_format = { type = "json_object" }, cat = "governors",ticket=ticket },
        function(ok, reply, _, err)
            if AI_Influence._govBusy[gid] ~= run then
                log("GOVREVIEW " .. gid .. " stale or repeated reply ignored - nothing changes")
                return
            end
            AI_Influence._govBusy[gid] = nil
            -- #906 S1 refused (nobody thought): nothing changes, no log line in his record; the next review asks again
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then log("GOVREVIEW " .. gid .. " held (" .. tostring(err) .. ") - nothing changes") return end
            if not ok or not reply or reply == "" then log("GOVREVIEW " .. gid .. " no reply - nothing changes") return end
            local obj = AI_Influence.GovDecodeReview(reply)
            if not obj then log("GOVREVIEW " .. gid .. " unparseable - nothing changes. raw=" .. tostring(reply):sub(1, 200)) return end
            local sitFp = AI_Influence.GovSituationKey(f, stationPic)
            -- CODEX GOV-STEWARD-1: a station-only review has no ship or military-request actuator.
            if stationonly then obj.orders, obj.request = {}, "" end
            if stationonly then obj.ship_order = nil end
            local rawStationActs = AI_Influence.GovExtractStationActions(obj)
            local stActs, stWhy, stNeedsDec = AI_Influence.GovFilterStationActions(rawStationActs, stationPic, {
                gid = gid, nowSec = tonumber(f.mdnow) or now(),
            })
            for _, sw in ipairs(stWhy) do log("GOVREVIEW " .. gid .. " station_action DROPPED - " .. sw) end
            local actRes = AI_Influence.GovExecStationActions(gid, f, stActs, stationPic)
            for _, sf in ipairs(actRes.failed or {}) do log("GOVREVIEW " .. gid .. " station_action FAILED - " .. sf) end
            local actSummary = (AI_Influence.GovActMode() >= 1) and AI_Influence.GovActBuildReport(actRes, stNeedsDec) or ""
            local actedStation = (#(actRes.applied or {}) > 0 or #(actRes.pendingFunds or {}) > 0)
            local proposedStation = (#(actRes.proposals or {}) > 0)
            if f._stationCareDue and tostring(f._stationCareFp or "") ~= "" then
                if actedStation or proposedStation then
                    AI_Influence.GovStampCare(gid, f._stationCareFp, f.mdnow, f.revbranch)
                else
                    log("GOVREVIEW " .. gid .. " station care no-op (0 executed, 0 proposed) - care cooldown not spent")
                end
            end
            if type(obj.policy) == "string" and obj.policy ~= "" and AI_Influence.WorkforceApplyGovPolicy then
                pcall(AI_Influence.WorkforceApplyGovPolicy, gid, sectors, obj.policy, tostring(f.gov or "Governor"))
            end
            local llmReport = tostring(obj.report or "")
            local shipOrderLine = ""
            if type(obj.ship_order) == "table" and AI_Influence.GovShipPropose and AI_Influence.GovShipMode and AI_Influence.GovShipMode() > 0 then
                local okSO, resSO = AI_Influence.GovShipPropose(
                    { gid = gid, gov = tostring(f.gov or "Governor"), govseed = tostring(f.govseed or ""), sectors = tostring(f.sectors or "") },
                    obj.ship_order
                )
                if okSO and type(resSO) == "table" and AI_Influence.GovShipReceiptText then
                    shipOrderLine = AI_Influence.GovShipReceiptText(resSO) or ""
                    log("GOVREVIEW " .. gid .. " ship_order " .. tostring(resSO.kind) .. ": " .. tostring(resSO.count) .. "x " .. tostring(resSO.ship))
                else
                    log("GOVREVIEW " .. gid .. " ship_order DROPPED - " .. tostring(resSO))
                end
            end
            -- CODEX GB3: diagnostic only, before the unchanged engine/order guards.
            if AI_Influence.OfficeCite then pcall(AI_Influence.OfficeCite, gid, tostring(obj.say or "") .. "\n" .. tostring(obj.request or "") .. "\n" .. tostring(obj.report or "")) end
            if reqonly and type(obj.orders) == "table" and #obj.orders > 0 then
                log("GOVREVIEW " .. gid .. " request-only: " .. #obj.orders .. " order(s) DROPPED - he commands no ships")
                obj.orders = {}   -- GOV-Q1
            end
            local rawOrders = AI_Influence.SanitizeOrders((type(obj.orders) == "table") and obj.orders or {})
            rawOrders = AI_Influence.ExpandWhoFromRoster(rawOrders, f.roster)
            local why
            local orders
            orders, why = AI_Influence.GovFilterOrders(rawOrders, f.roster, sectors, f.overruled)
            for _, w in ipairs(why) do log("GOVREVIEW " .. gid .. " step DROPPED - " .. w) end
            local busy
            orders, busy = AI_Influence.DropBusyRepeats(orders, f.roster)
            if busy > 0 then log("GOVREVIEW " .. gid .. " " .. busy .. " step(s) dropped - already doing it, or the player's own orders") end
            local dispatchedProspects, droppedProspects = {}, {}
            for _, w in ipairs(why) do
                if tostring(w):sub(1, 9) == "prospect " then droppedProspects[#droppedProspects + 1] = tostring(w) end
            end
            for _, o in ipairs(orders) do
                if o.verb == "prospect" then dispatchedProspects[#dispatchedProspects + 1] = o end
            end
            local gTitlePr = AI_Influence.GovTitle(f.gov)
            for pidx, prWhy in ipairs(droppedProspects) do
                AI_Influence._govProspectSeq = (AI_Influence._govProspectSeq or 0) + 1
                AI_Influence.GovLogRecord(gTitlePr .. ": " .. prWhy .. ".",
                    "govpdrop:" .. gid .. ":" .. tostring(pidx) .. ":" .. tostring(AI_Influence._govProspectSeq), now())
            end
            local list = AI_Influence.GovPayloads(orders, nil, { gid = gid, station = f.station })
            -- #536 missions to officers: MD seats each as the officer's plan on a mandate from this governor
            for _, o in ipairs(orders) do
                if o.verb == "delegate" then
                    AI_Influence._govShip[o.who] = gid
                    pcall(function() AddUITriggeredEvent("ai_influence", "gov_delegate",
                        { gid = gid, oid = o.who, text = tostring(o.text or ""):gsub("|", "/") }) end)
                    list[#list + 1] = { cmdid = o.who, v1 = "delegate" }
                    log("GOVREVIEW " .. gid .. " delegated a mission -> officer " .. o.who .. ": " .. tostring(o.text):sub(1, 160))
                end
            end
            local cleanSay, cleanReport, unbackedSt = AI_Influence.GovReconcileStationSay(obj.say, llmReport, actRes, stNeedsDec, #list)
            if #unbackedSt > 0 then
                log("GOVREVIEW " .. gid .. " SAYDO station_action unbacked (" .. table.concat(unbackedSt, ",") .. ") - reconciled say/report to executed facts")
            end
            local unbackedPr
            cleanSay, cleanReport, unbackedPr = AI_Influence.GovReconcileProspectSay(cleanSay, cleanReport, dispatchedProspects, droppedProspects)
            if #unbackedPr > 0 then
                log("GOVREVIEW " .. gid .. " SAYDO prospect (" .. table.concat(unbackedPr, ",") .. ") - reconciled say/report to honest facts")
            end
            obj.say = cleanSay
            obj.report = (cleanReport ~= "" and shipOrderLine ~= "") and (cleanReport .. " " .. shipOrderLine)
                or (cleanReport ~= "" and cleanReport or shipOrderLine)
            local batchShips, batchWant = {}, 0
            AI_Influence._govBatchSeq = (AI_Influence._govBatchSeq or 0) + 1
            local batchId = "grb_" .. gid .. "_" .. tostring(AI_Influence._govBatchSeq)
            for _, p in ipairs(list) do
              if p.v1 ~= "delegate" or p.n then
                AI_Influence._govShip[p.cmdid] = gid
                if p.cmdid and not batchShips[p.cmdid] then
                    batchShips[p.cmdid] = { verb = tostring(p.v1 or ""), sector = tostring(p.s1 or "") }
                    batchWant = batchWant + 1
                    AI_Influence._govShipBatch[p.cmdid] = batchId
                end
                if AI_Influence.TrackerWords then AI_Influence.TrackerWords(p.cmdid, "governor " .. tostring(f.gov or ""), obj.say) end
                pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", p) end)
                log("GOVREVIEW " .. gid .. " dispatched " .. tostring(p.v1) .. " -> " .. tostring(p.cmdid)
                    .. ((p.s1 and p.s1 ~= "") and (" in " .. p.s1) or "") .. ((p.e1 and p.e1 ~= "") and (" escorting " .. p.e1) or ""))
              end
            end
            if batchWant > 0 then
                AI_Influence._govReviewBatch[batchId] = {
                    id = batchId, gid = gid,
                    gov = AI_Influence.GovSender(f.gov),
                    defaultSec = (type(sectors) == "table" and sectors[1]) or "",
                    ships = batchShips, want = batchWant, got = 0, accepted = 0,
                    verbs = {}, places = {}, logged = false, t = now(),
                }
            end
            AI_Influence._govLast[gid] = { say = tostring(obj.say or ""):sub(1, 160), n = #list, t = now() }
            -- #535 the review goes into his log in the save (accountability; the tracker reads it after a reload)
            local refused = #why + busy
            pcall(function() AddUITriggeredEvent("ai_influence", "gov_log", { gid = gid,
                reviewSeat = f.revseat, reviewBranch = f.revbranch, reviewSeed = f.govseed,
                line = (tostring(obj.say or "no decision recorded"):sub(1, 140) .. " [" .. #list .. " order" .. (#list == 1 and "" or "s")
                    .. (refused > 0 and (", " .. refused .. " dropped") or "") .. ((f.urgent and f.urgent ~= "") and ", URGENT" or "") .. (reqonly and ", no ships" or "") .. "]"):gsub("|", "/") }) end)
            log("GOVREVIEW " .. gid .. " say=" .. tostring(obj.say or ""):sub(1, 160) .. " orders=" .. #list .. " dropped=" .. #why + busy)
            local urgent = tostring(f.urgent or "") ~= ""
            local stationSent = false
            local decisionStation = (proposedStation or #(stNeedsDec or {}) > 0)
            local actedAny = (#list > 0 or actedStation)
            local batchRec = (batchWant > 0) and AI_Influence._govReviewBatch[batchId] or nil
            if batchRec then
                -- GEMINI #194 FIX #2 (say=do): hold player inbox/station report until MD order_outcome settles
                -- so withheld/skipped orders are never reported as issued.
                local rtRaw = tostring(obj.report or ""):gsub("^%s+", "")
                local wantsReport = (stationDue == true) or (not stationonly and (actedAny or decisionStation or (tonumber(f.hostn) or 0) > 0 or urgent))
                if wantsReport then
                    batchRec.pendingReport = {
                        kind = stationDue and "station" or "comms",
                        f = f,
                        gid = gid,
                        stationPic = stationPic,
                        rtRaw = rtRaw,
                        say = obj.say,
                        actSummary = actSummary,
                        actedStation = actedStation,
                        hasDelegate = (#list > batchWant),
                        hasDecision = decisionStation,
                        urgent = urgent,
                        sitFp = sitFp,
                        ctx = {
                            say = obj.say,
                            actSummary = actSummary,
                            urgent = tostring(f.urgent or ""),
                            defaultSec = (type(sectors) == "table" and sectors[1]) or "",
                        },
                    }
                end
            else
                if stationDue then
                    local words = type(obj.report) == "string" and obj.report:match("^%s*(.-)%s*$") or ""
                    if actSummary ~= "" then
                        words = (words ~= "") and (actSummary .. "\n\n" .. words) or actSummary
                    end
                    if words == "" then words = type(obj.say) == "string" and obj.say or "" end
                    stationSent = AI_Influence.GovStationSend(f, stationPic, words)
                    if stationSent then
                        AI_Influence._govPendingSitFp = AI_Influence._govPendingSitFp or {}
                        AI_Influence._govPendingSitFp[gid] = {
                            sitFp = (sitFp ~= "" and sitFp or nil),
                            ukey = AI_Influence.GovUrgentKey(f.urgent),
                        }
                    else
                        log("GOVREVIEW " .. gid .. " station report not submitted; delivered state unchanged")
                    end
                elseif stationonly and actedStation and actSummary ~= "" then
                    local stnRepMode = tonumber((AI_Influence.GOV_STEWARD or {}).reports) or 1
                    local repParent = tonumber((AI_Influence.GOV_REPORT or {}).MODE) or 2
                    if stnRepMode >= 1 and repParent >= 2 then
                        report(f, gid, actSummary, { acted = true, hasDecision = decisionStation, sitFp = sitFp })
                    end
                end
                if not stationSent and not stationonly and (actedAny or decisionStation or (tonumber(f.hostn) or 0) > 0 or urgent) then
                    -- #531b a report is OWED when he acted (live: the floor model left "report" empty after re-tasking 27
                    -- ships, and the player heard nothing). His own one-line decision stands in, with the engine's count.
                    local rt = tostring(obj.report or ""):gsub("^%s+", "")
                    if actSummary ~= "" then
                        rt = (rt ~= "") and (actSummary .. " " .. rt) or actSummary
                    elseif rt == "" and urgent and #list == 0 then
                        rt = f.urgent .. ". " .. tostring(obj.say or "I am holding my forces.")
                        log("GOVREVIEW " .. gid .. " urgent review with no report and no orders - the fact and his decision are sent")
                    elseif rt == "" and #list > 0 then
                        rt = tostring(obj.say or "I have re-tasked ships under my governorship.") .. " (" .. #list .. " ship"
                            .. (#list == 1 and "" or "s") .. " re-tasked.)"
                        log("GOVREVIEW " .. gid .. " report field empty - his decision line is sent instead")
                    end
                    report(f, gid, rt, { acted = actedAny, hasDecision = decisionStation, sitFp = sitFp })
                end
            end
            -- #670 force is requested from military command, never commanded
            AI_Influence._govBySeed = AI_Influence._govBySeed or {}
            if tostring(f.govseed or "") ~= "" then
                AI_Influence._govBySeed[tostring(f.govseed)] = { gid = gid, gov = tostring(f.gov or ""), sectors = sectors }
            end
            local due, rq = AI_Influence.GovRequestDue(AI_Influence._govRequested[gid], now(), (type(obj.request) == "string") and obj.request or "")
            if rq ~= "" and not due then log("GOVREQUEST " .. gid .. " held (asked recently): " .. rq:sub(1, 120)) end
            -- #672 the chain of command takes it first (an officer in his sectors, up to the top of that chain)
            local routed, milRec = false, nil
            if due and AI_Influence.MilreqFile then
                local okR, r, rec = pcall(AI_Influence.MilreqFile, { gid = gid, govseed = tostring(f.govseed or ""), gov = tostring(f.gov or ""), sectors = sectors, text = rq })
                routed = okR and r == true
                if okR and type(rec) == "table" then milRec = rec end
                if routed then
                    if not milRec or milRec.outcome ~= "queue_full" then
                        AI_Influence._govRequested[gid] = { t = now(), key = rq:lower():gsub("[^%a%d ]", ""):sub(1, 48) }
                    end
                    local tag = milRec and (" [" .. tostring(milRec.outcome) .. (milRec.id and (" #" .. tostring(milRec.id)) or "") .. "]") or ""
                    log("GOVREQUEST " .. gid .. " -> up the chain of command" .. tag .. ": " .. rq:sub(1, 200))
                end
            end
            if due and not routed then
                AI_Influence._govRequested[gid] = { t = now(), key = rq:lower():gsub("[^%a%d ]", ""):sub(1, 48) }
                log("GOVREQUEST " .. gid .. " -> military command: " .. rq:sub(1, 200))
                local okDir, resDir = pcall(function() return AddUITriggeredEvent("ai_influence", "comms_incoming", {
                    title = "REQUEST - " .. AI_Influence.GovTitle(f.gov) .. " to military command",
                    body = rq:sub(1, 400), sender = AI_Influence.GovSender(f.gov), priority = "high", cmdid = "",
                }) end)
                if okDir and resDir ~= false then
                    local gTitle = AI_Influence.GovTitle(f.gov)
                    local secStr = (type(sectors) == "table" and #sectors > 0) and table.concat(sectors, " + ") or ""
                    AI_Influence.GovLogRecord(gTitle .. " filed a security request with military command"
                        .. (secStr ~= "" and (" for " .. secStr) or "") .. ".",
                        "milreq_direct:" .. gid .. ":" .. tostring(math.floor(now())))
                end
            end
        end)
    end)
    if not ok then abandonMemory(gid, run, "review failed: " .. tostring(err):sub(1,160)) end
    end
    AI_Influence.GovMemoryRefresh(gid, f.govseed, names, continueReview)
end


-- CODEX GB1/GB2: branch-fenced, read-only views of the engine and governor records.
local A = AI_Influence
A.GOV_ABROAD = A.GOV_ABROAD or { realms = 1 }
if A.GOV_ABROAD.facts == nil then A.GOV_ABROAD.facts = 1 end
local territory, territoryRequest, territorySequence = nil, nil, 0
local territoryIncarnation = tostring({}):gsub("[^%w]", "")
local function territoryBranch()
    local j = AI_Influence.JournalStatus and AI_Influence.JournalStatus()
    local play, branch = tostring(j and j.playId or ""), tostring(j and j.branch or "")
    if play:match("^[1-9]%d*$") and branch:match("^[1-9]%d*$") then return play, branch end
end

local function territoryCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = territoryCopy(v) end
    return copy
end

local function territoryView()
    return {
        realm = { id = "player" },
        available = { sectors = false, governors = false, chain = false, seats = false, purse = false,
                      orders = false, standing = false, log = false, offices = false },
        counts = {}, sectors = {}, holdings = {}, orders = {}, standing = {}, log = {}
    }
end

local function currentTerritory()
    local play, branch = territoryBranch()
    if territory and territory.play == play and territory.branch == branch then return territory end
end

local function knownDiplomaticRealm(id)
    if id == "xenon" or id == "khaak" or type(IsFactionKnown) ~= "function" then return false end
    local ok, known = pcall(IsFactionKnown, id)
    return ok and known == true
end

local function foreignCatalog()
    local catalog
    local function add(rows, inLibrary)
        if type(rows) ~= "table" then return end
        catalog = catalog or {}
        for _, row in ipairs(rows) do
            if type(row) == "table" and type(row.id) == "string" and row.id:match("^[%w_%-]+$")
                and row.id ~= "player" and not catalog[row.id] and type(row.name) == "string" and row.name ~= "" then
                local known = knownDiplomaticRealm(row.id)
                if inLibrary or (known and row.name ~= row.id) then
                    catalog[row.id] = { id = row.id, name = row.name, known = known, inLibrary = inLibrary }
                end
            end
        end
    end
    if type(GetLibrary) == "function" then
        local ok, realms = pcall(GetLibrary, "factions")
        if ok then add(realms, true) end
    end
    -- DOSSIER's relation source knows named factions that the library can omit.
    if type(A.HubFactions) == "function" then
        local ok, realms = pcall(A.HubFactions)
        if ok then add(realms, false) end
    end
    return catalog
end

local function foreignVisible(row)
    local mode = A.GOV_ABROAD.realms
    return row and ((mode == 2 and row.inLibrary) or (mode == 1 and row.known))
end

function A.GovernmentLine(realm)
    local picture = currentTerritory()
    if realm == nil or realm == "player" then
        local view = picture and territoryCopy(picture.view) or territoryView()
        -- GB3: implementation availability only; never call the getter back from its holder projection.
        view.available.offices = type(A.OfficeWarrant) == "function" and A.GOV and A.GOV.build and A.GOV.build.GB3 == true or false
        if A.GovLogAvailable and A.GovLogAvailable() then
            view.available.log = true
            view.log = A.GovLogEntries()
        end
        return view
    end
    local row = picture and picture.realms and picture.realms[realm]
    if not foreignVisible(row) then return nil end
    local view = territoryView()
    view.realm = { id = row.id, name = row.name }
    local units = picture.foreign and picture.foreign[realm]
    if units and #units.rows > 0 then
        view.available.sectors = true
        view.counts.sectors, view.counts.systems = #units.rows, units.systems
        view.sectors = territoryCopy(units.rows)
    end
    local law, exact
    if A.LawFaction then law, exact = A.LawFaction(realm) end
    local title = exact and law and law.terms and law.terms.sovereign
    view.available.institution = type(title) == "string" and title ~= ""
    if view.available.institution then view.institution = { head = title, source = "LAW" } end
    local act = picture.publicActs and picture.publicActs[realm]
    view.available.public_record = picture.publicActs ~= nil
    view.available.last_act = act ~= nil
    view.last_act = territoryCopy(act)
    local contacts = A.GOV_ABROAD.facts == 1 and picture.contacts or nil
    view.available.contacts = contacts ~= nil
    if contacts then view.contacts = territoryCopy(contacts[realm] or {}) end
    local reports = A.GOV_ABROAD.facts == 1 and picture.agentReports or nil
    view.available.agent_reports = reports ~= nil
    if reports then view.agent_reports = territoryCopy(reports[realm] or {}) end
    return view
end

function A.GovernmentRealms()
    local picture = currentTerritory()
    local rows = {}
    for _, row in pairs(picture and picture.realms or {}) do
        if foreignVisible(row) then rows[#rows + 1] = { id = row.id, name = row.name } end
    end
    table.sort(rows, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    table.insert(rows, 1, { id = "player", name = picture and picture.view.realm.name })
    return rows
end

function AI_Influence.GovernmentRefresh()
    local play, branch = territoryBranch()
    if not play or not AddUITriggeredEvent then return false end
    local now = memoryClock()
    if territoryRequest and territoryRequest.play == play and territoryRequest.branch == branch
        and now >= territoryRequest.at and now - territoryRequest.at < 5 then return false end
    territorySequence = territorySequence + 1
    local request = territoryIncarnation .. "_" .. territorySequence
    local catalog
    if A.GOV_ABROAD.realms ~= 0 then catalog = foreignCatalog() end
    local earned = catalog and A.GOV_ABROAD.facts == 1
    territoryRequest = { request = request, play = play, branch = branch, at = now, realms = catalog, earned = earned }
    local ok = pcall(AddUITriggeredEvent, "ai_influence", "government_territory",
        { request = request, play = play, branch = branch, foreign = catalog and 1 or 0, earned = earned and 1 or 0 })
    if not ok then territoryRequest = nil end
    return ok
end

local function finishTerritory(r)
    local view = territoryView()
    local counts = view.counts
    view.realm.name = r.name
    view.available.sectors, view.available.governors = true, r.ready
    counts.sectors, counts.holdings, counts.systems, counts.stations = 0, 0, 0, #r.stations
    local systems, governors = {}, {}
    if r.ready then counts.governed, counts.direct, counts.governors = 0, 0, 0 end
    for _, row in pairs(r.units) do
        if not r.systems[row.system_id] then return nil end
        row.system = r.systems[row.system_id]
        if not systems[row.system_id] then
            systems[row.system_id] = true
            counts.systems = counts.systems + 1
        end
        row.kind = row.owner == "player" and "sector" or "holding"
        local k = row.kind == "sector" and "sectors" or "holdings"
        counts[k] = counts[k] + 1
        row.station_count = 0
        row.governors = r.ready and {} or nil
        view.sectors[#view.sectors + 1] = row
    end
    local stations = {}
    for _, station in ipairs(r.stations) do
        local row = r.units[station.sector_id]
        if not row or stations[station.id] then return nil end
        stations[station.id] = true
        row.station_count = row.station_count + 1
        if row.kind == "holding" then
            station.sector, station.owner = row.name, row.owner
            view.holdings[#view.holdings + 1] = station
        end
    end
    for _, link in ipairs(r.links) do
        local row = r.units[link.sector_id]
        if not row or not row.governors then return nil end
        row.governors[#row.governors + 1] = { token = link.token, name = link.name,
            station_id = link.station_id, station = link.station_id }
        if not governors[link.token] then
            governors[link.token] = true
            counts.governors = counts.governors + 1
        end
        if link.review and link.review >= 0 then row.last_review = math.max(row.last_review or 0, link.review) end
    end
    for _, row in ipairs(view.sectors) do
        if row.kind == "holding" and row.station_count == 0 then return nil end
        if r.ready then
            table.sort(row.governors, function(a, b) return a.station_id < b.station_id end)
            row.governor = #row.governors == 1 and row.governors[1] or nil
            row.rule = #row.governors > 0 and "governed" or "direct"
            counts[row.rule] = counts[row.rule] + 1
        end
    end
    table.sort(view.sectors, function(a, b)
        if a.system_id ~= b.system_id then return a.system_id < b.system_id end
        return a.id < b.id
    end)
    table.sort(view.holdings, function(a, b) return a.id < b.id end)
    view.realm.size = counts.sectors == 0 and "HOLDINGS" or counts.sectors < 5 and "TERRITORY" or "DOMINION"
    return view
end

local function finishForeign(r, expected)
    if not r.realms or expected ~= r.foreignCount then return nil end
    local result = {}
    for _, row in pairs(r.foreignUnits) do
        local system = r.foreignSystems[row.system_id]
        if not system then return nil end
        if r.realms[row.owner] then
            local entry = result[row.owner]
            if not entry then
                entry = { rows = {}, systems = 0, seen = {} }
                result[row.owner] = entry
            end
            row.system = system
            entry.rows[#entry.rows + 1] = row
            if not entry.seen[row.system_id] then
                entry.seen[row.system_id], entry.systems = true, entry.systems + 1
            end
        end
    end
    for _, entry in pairs(result) do
        table.sort(entry.rows, function(a, b)
            if a.system_id ~= b.system_id then return a.system_id < b.system_id end
            return a.id < b.id
        end)
        entry.seen = nil
    end
    return result
end

-- Strat_apply's successful outward event is the authority for this record.
local outwardKinds = {
    declare_war = "war", accept_peace = "peace", surrender = "peace",
    accept_alliance = "pact", break_alliance = "pact", demand_reparations = "pact",
    denounce = "shift", ultimatum = "shift", seek_peace = "shift", offer_alliance = "shift", refuse_peace = "shift",
}

local function publicCouncilAct(event)
    if type(event) ~= "table" or type(event.to) ~= "string" or type(event.k) ~= "string" or outwardKinds[event.to] ~= event.k
        or (event.src and event.src ~= "engine") or (event.st ~= nil and type(event.st) ~= "string")
        or (event.tt and event.tt ~= "") or (event.u and event.u ~= event.to)
        or type(event.af) ~= "string" or not event.af:match("^[%w_%-]+$") or event.org ~= event.af
        or type(event.bf) ~= "string" or not event.bf:match("^[%w_%-]+$") or event.bf == event.af then return nil end
    -- Older successful council wires had no visibility field, but retained a published statement.
    if event.vis ~= "public" and (event.vis ~= nil or type(event.st) ~= "string" or event.st == "") then return nil end
    if type(event.a) ~= "string" or type(event.b) ~= "string" then return nil end
    local news = A.NewsCompose(event, event.a, event.b)
    if news then
        return { action = event.to, issuer = event.af, target = event.bf, source = "DISPATCH",
                 headline = news.head, statement = event.st, hour = tonumber(event.d) }
    end
end

local function readGovernmentCard(read, count)
    if not read or not count or read.bad or count > 96 or count ~= read.count then return nil end
    if count == 0 then return {} end
    if not A.DecodeCard then return nil end
    for i = 1, count do if not read.parts[i] then return nil end end
    local card, reason = A.DecodeCard(table.concat(read.parts))
    if reason == "ok" and type(card) == "table" then return card end
end

local function finishPublicActs(r, count)
    local card = readGovernmentCard(r.world, count)
    if not card or not A.NewsCompose then return nil end
    if count == 0 then return {} end
    if type(card.evts) ~= "table" then return nil end
    local latest = {}
    for _, event in ipairs(card.evts) do
        local act = publicCouncilAct(event)
        if act and r.realms[act.issuer] then latest[act.issuer] = act end
    end
    return latest
end

local function finishContacts(r, count)
    local card = readGovernmentCard(r.people, count)
    if not card then return nil end
    -- The legacy People list was saved before in-person meetings were recorded.
    if count == 0 or (card.meetings == nil and type(card.list) == "table") then return {} end
    if type(card.meetings) ~= "table" then return nil end
    local byRealm, seen = {}, {}
    -- The People card stores the most recent encounters last.
    for i = #card.meetings, 1, -1 do
        local m = card.meetings[i]
        if type(m) == "table" and type(m.token) == "string" and m.token:match("^npcm?%d+$")
            and m.play == r.play and type(m.at) == "number" and m.at >= 0 and m.at < math.huge
            and type(m.name) == "string" and m.name ~= "" and type(m.role) == "string"
            and A.PEOPLE and A.PEOPLE.ROLES[m.role] and r.realms[m.fac] and not seen[m.token]
            and (m.branch == r.branch or (A.JournalTimeFits and A.JournalTimeFits(m.play, m.branch, m.at))) then
            local list = byRealm[m.fac] or {}
            byRealm[m.fac], seen[m.token] = list, true
            list[#list + 1] = { token = m.token, name = m.name, role = m.role, at = m.at, source = "MET",
                                post = type(m.post) == "string" and m.post or nil }
        end
    end
    return byRealm
end

local function finishAgentReports(r, count)
    local card = readGovernmentCard(r.intel, count)
    if not card then return nil end
    if count == 0 then return {} end
    if type(card.secrets) ~= "table" or not A.IntelBody or not A.IntelAssess then return nil end
    local reports = {}
    for _, entry in ipairs(card.secrets) do
        if type(entry) == "table" and entry.how == "agent" and entry.dom == "political"
            and (entry.owner == "player" or (entry.owner == nil and entry.org == "player"))
            and type(entry.src) == "string" and r.realms[entry.src]
            and (entry.body == nil or type(entry.body) == "string") and type(entry.tt) == "string" then
            local body, hour = A.IntelBody(entry), tonumber(entry.d)
            if body:match("%S") and hour and hour >= 0 and hour < math.huge then
                local _, _, _, confidence = A.IntelAssess(entry)
                local list = reports[entry.src] or {}
                reports[entry.src] = list
                list[#list + 1] = { statement = body, hour = hour, confidence = confidence, source = "AGENT REPORT",
                                    disputed = entry.disputed == true }
            end
        end
    end
    for _, list in pairs(reports) do
        table.sort(list, function(a, b) return a.hour > b.hour end)
        while #list > 3 do table.remove(list) end
    end
    return reports
end

local function receiveGovernmentPart(read, kind, body)
    if not read then return end
    local index, bytes, part = 1, #body, body
    if kind:sub(-4) == "part" then
        index, bytes, part = body:match("^(%d+)|(%d+)|(.*)$")
        index, bytes = tonumber(index), tonumber(bytes)
    end
    if not index or index < 1 or index > 96 or bytes == 0 or bytes > 48000 or #part ~= bytes or read.parts[index] then
        read.bad = true
    else
        read.parts[index], read.count = part, read.count + 1
    end
end

local function onTerritory(_, wire)
    local request, play, branch, kind, body = tostring(wire or ""):match("^([^|]+)|(%d+)|(%d+)|(%a+)|(.*)$")
    local r = territoryRequest
    if not r or request ~= r.request or play ~= r.play or branch ~= r.branch then return end
    local currentPlay, currentBranch = territoryBranch()
    if play ~= currentPlay or branch ~= currentBranch then return end
    if kind == "begin" and not r.units then
        local ready, name = body:match("^([01])|(.*)$")
        if not ready then return end
        r.ready, r.name = ready == "1", name
        r.units, r.systems, r.stations, r.links, r.unitCount = {}, {}, {}, {}, 0
        if r.realms then
            r.foreignUnits, r.foreignSystems, r.foreignCount = {}, {}, 0
            r.world = { parts = {}, count = 0 }
            if r.earned then
                r.people = { parts = {}, count = 0 }
                r.intel = { parts = {}, count = 0 }
            end
        end
    elseif r.units then
        -- The final field is always the display name; a renamed station may contain '|'.
        if kind == "system" then
            local id, name = body:match("^([^|]+)|(.*)$")
            if id then r.systems[id] = name end
        elseif kind == "unit" then
            local id, system, owner, name = body:match("^([^|]+)|([^|]+)|([^|]*)|(.*)$")
            if id and not r.units[id] then
                r.units[id] = { id = id, name = name, system_id = system, owner = owner }
                r.unitCount = r.unitCount + 1
            end
        elseif kind == "station" then
            local id, sector, name = body:match("^([%w%-]+)|([^|]+)|(.*)$")
            if id then r.stations[#r.stations + 1] = { id = id, sector_id = sector, name = name } end
        elseif kind == "governor" then
            local sector, station, seed, review, name = body:match("^([^|]+)|([%w%-]+)|(-?%d+)|(-?%d+)|(.*)$")
            if sector then
                r.links[#r.links + 1] = { sector_id = sector, station_id = station, name = name,
                                        token = "npc" .. seed:gsub("%-", "m"), review = tonumber(review) }
                AI_Influence._govBySeed = AI_Influence._govBySeed or {}
                local cur = AI_Influence._govBySeed[seed] or { sectors = {} }
                cur.gid, cur.gov = station, name
                local secRow = r.units and r.units[sector]
                if secRow and type(secRow.name) == "string" and secRow.name ~= "" then
                    local seen = false
                    for _, s in ipairs(cur.sectors or {}) do if s == secRow.name then seen = true; break end end
                    if not seen then cur.sectors = cur.sectors or {}; cur.sectors[#cur.sectors + 1] = secRow.name end
                end
                AI_Influence._govBySeed[seed] = cur
            end
        elseif kind == "foreignsystem" and r.foreignSystems then
            local id, name = body:match("^([^|]+)|(.+)$")
            if id then r.foreignSystems[id] = name end
        elseif kind == "foreignunit" and r.foreignUnits then
            local id, system, owner, name = body:match("^([^|]+)|([^|]+)|([%w_%-]+)|(.+)$")
            if id and not r.foreignUnits[id] then
                r.foreignUnits[id] = { id = id, name = name, system_id = system, owner = owner, kind = "sector", source = "MAP" }
                r.foreignCount = r.foreignCount + 1
            end
        elseif kind == "world" or kind == "worldpart" then
            receiveGovernmentPart(r.world, kind, body)
        elseif kind == "people" or kind == "peoplepart" then
            receiveGovernmentPart(r.people, kind, body)
        elseif kind == "intel" or kind == "intelpart" then
            receiveGovernmentPart(r.intel, kind, body)
        elseif kind == "end" then
            territoryRequest = nil
            local units, stations, links, foreign, world, people, intel = body:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$")
            if not units then units, stations, links, foreign, world, people = body:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$") end
            if not units then units, stations, links, foreign, world = body:match("^(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$") end
            if not units then units, stations, links, foreign = body:match("^(%d+)|(%d+)|(%d+)|(%d+)$") end
            if not units then units, stations, links = body:match("^(%d+)|(%d+)|(%d+)$") end
            if tonumber(units) == r.unitCount and tonumber(stations) == #r.stations and tonumber(links) == #r.links then
                local view = finishTerritory(r)
                if view then
                    territory = { play = play, branch = branch, view = view, realms = r.realms,
                                  foreign = foreign and finishForeign(r, tonumber(foreign)),
                                  publicActs = finishPublicActs(r, tonumber(world)), contacts = finishContacts(r, tonumber(people)),
                                  agentReports = finishAgentReports(r, tonumber(intel)) }
                end
            end
        end
    end
end

-- GEMINI GOV 7 slice 2: when A.GOVSEAT.mode == 2 (ON), at his review a governor queues MD Gov_seat for each pilotless
-- civilian ship of yours in his sectors (one try an hour per ship). Nothing is logged to THE LOG or notified until MD's
-- Gov_seat_watch reads back the seated pilot at the helm by seed (AIChat.gov_seat ok=1 -> GovSeatResult).
AI_Influence._govseatAuto = AI_Influence._govseatAuto or {}
function AI_Influence.GovSeatAuto(gid, f)
    local A = AI_Influence
    if not (A.GOVSEAT and tonumber(A.GOVSEAT.mode) == 2) or type(f) ~= "table" or not A.GovSeatShipsIn or not AddUITriggeredEvent then
        return 0
    end
    local secList = A.GovSectorList and A.GovSectorList(f.sectors) or {}
    if #secList == 0 then return 0 end
    local holder = { sectors = {} }
    for _, nm in ipairs(secList) do
        if tostring(nm or "") ~= "" then holder.sectors[#holder.sectors + 1] = { name = tostring(nm) } end
    end
    if #holder.sectors == 0 then return 0 end
    local rows = A.GovSeatShipsIn(holder)
    if type(rows) ~= "table" then return 0 end
    local inFlight = {}
    for _, pend in pairs(A._govseatPending or {}) do
        if type(pend) == "table" and tostring(pend.idc or "") ~= "" then inFlight[tostring(pend.idc)] = true end
    end
    local seed = tostring(f.govseed or "")
    local govTok = (seed ~= "") and ("npc" .. seed:gsub("%-", "m")) or ""
    local who = (tostring(f.gov or "") ~= "") and tostring(f.gov) or "Your governor"
    local t = (GetCurTime and tonumber(GetCurTime())) or 0
    A._govseatAuto = A._govseatAuto or {}
    A._govseatPending = A._govseatPending or {}
    local asked = 0
    for _, r in ipairs(rows) do
        local idc = tostring(r.idc or "")
        if r.civil and not r.piloted and idc ~= "" and not inFlight[idc] then
            local last = tonumber(A._govseatAuto[idc])
            if last == nil or t - last > 3600 then
                A._govseatAuto[idc] = t   -- one try an hour per ship, whatever MD answers
                local tx = "gsa" .. idc .. "_" .. math.floor(t) .. "_" .. (asked + 1)
                local ok = pcall(AddUITriggeredEvent, "ai_influence", "gov_seat", { idc = idc, tx = tx, gov = who })
                if ok then
                    asked = asked + 1
                    inFlight[idc] = true
                    A._govseatPending[tx] = {
                        token = govTok, gov = who, ship = tostring(r.name or ""),
                        sector = tostring(r.sector or ""), idc = idc, auto = true, t = t,
                    }
                    log("GOVSEAT AUTO " .. tostring(gid or "") .. " tx=" .. tx .. ": asked MD for a captain from her own crew aboard " .. idc .. " " .. tostring(r.name or ""))
                end
            end
        end
    end
    return asked
end

if RegisterEvent then
    RegisterEvent("AIChat.government_territory", onTerritory)
    RegisterEvent("AIChat.mod_reset", function()
        territory, territoryRequest = nil, nil
        AI_Influence._govLog = { entries = {}, seen = {}, loaded = false, hydrating = false }
        AI_Influence._govseatAuto = {}
        AI_Influence._govAllow = {}
        AI_Influence._govAllowBranch = nil
        AI_Influence._govAllowSyncedBranch = nil
        AI_Influence._govAllowSyncAsk = nil
        AI_Influence._govCare = {}
        AI_Influence._govProposals = {}
        AI_Influence._govActLog = {}
        AI_Influence._govActPend = {}
        AI_Influence._govReported = {}
        AI_Influence._govPendingSitFp = {}
        AI_Influence._govMdClock = nil
        AI_Influence._govActConfig = nil
        AI_Influence._govProspect = {}
        AI_Influence._govProspectLast = {}
        AI_Influence._govProspectLogged = {}
        AI_Influence._govReviewBatch = {}
        AI_Influence._govShipBatch = {}
    end)
    RegisterEvent("AIChat.govreview", onGovReview)
    RegisterEvent("AIChat.poll", function()
        if AI_Influence._govReviewBatch and next(AI_Influence._govReviewBatch) then
            AI_Influence.GovFlushStaleBatches(now())
        end
    end)
    RegisterEvent("AIChat.gov_conversation_scope", onGovConversationScope)
    RegisterEvent("AIChat.gov_event", function(_, params) AI_Influence.GovLogOnEvent(params) end)
    RegisterEvent("AIChat.gov_prospect", AI_Influence.GovProspectEvent)
    RegisterEvent("AIChat.gov_act_fund_done", AI_Influence.GovActFundDone)
    RegisterEvent("AIChat.gov_act_sync", function(_, raw) AI_Influence.GovActSync(raw) end)
    RegisterEvent("AIChat.play_id", function() AI_Influence.GovActRequestSync() end)
    -- aic_reports registers order_outcome with a closure that looks OrderOutcome up at call time
    local orig = AI_Influence.OrderOutcome
    if orig and not AI_Influence._govWrapped then
        AI_Influence._govWrapped = true
        AI_Influence.OrderOutcome = function(params)
            orig(params)
            pcall(AI_Influence.GovNoteOutcome, params)
        end
    end
end

if AI_Influence.GuardStore then
    AI_Influence.GuardStore(GOVLOG_TOKEN, saveGovLogRaw, AI_Influence.GovLogHydrate)
else
    AI_Influence.GovLogHydrate()
end

log("aic_governor.lua loaded")
