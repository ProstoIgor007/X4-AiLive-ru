-- aic_world.lua - SETUP-1 THE WORLD (Ken approved DEC-103 2026-11-04 "with the house rules page"; canvas World approved DEC-109
-- 2026-11-05). Slice 1: HOUSE RULES - the commander's own rules for how this galaxy tells its story, after the Bannerlord AI
-- Influence mod's rules/ files. Four slots, one line per rule (X4's edit box is single-line):
--   CONVERSATIONS   every reply a character gives you: hails, the comms, calls they make to you, the table
--   ORDERS_COMBAT   your officers answering an order, their SITREPs, the battle tracker's reports
--   EVENTS          the writer of galaxy events and the fleet news
--   STATEMENTS      faction councils, their leaders' statements, offers and answers in diplomacy
-- HOUSE RULES IS NOT DOCTRINE: doctrine tenets are orders to your own officers; a house rule binds every character's storytelling
-- and NEVER changes dice, money, ships or orders - the engine wins (the text says so to the model).
-- Who reads it: A.WorldPromptFor(slot, T) -> the text a call of that slot adds, or nil (setting OFF / no rule on). The calls
-- that read it are the SPEC-912 compiler's (Codex): the plug is the board's SETUP-1 contract row (v2); until a call lists the
-- provider, nothing here reaches a prompt (the page says so). Kept in the save: card "aic_world".
-- SETTINGS: SOCIAL > Conversation "House rules" ON* / OFF (aic_tune.lua s_houseRules -> A.WORLD.rulesOn).
-- One owner: Claude (split by feature, Ken 2026-11-05).

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][WORLD] " .. tostring(m)) end end

A.WORLD = A.WORLD or { rulesOn = true }
if A.WORLD.rulesOn == nil then A.WORLD.rulesOn = true end
A.WORLD.SLOTS = { "CONVERSATIONS", "ORDERS_COMBAT", "EVENTS", "STATEMENTS" }
A.WORLD.SLOT_NAME = { CONVERSATIONS = "CONVERSATIONS", ORDERS_COMBAT = "ORDERS AND COMBAT", EVENTS = "GALAXY EVENTS", STATEMENTS = "FACTION STATEMENTS" }
A.WORLD.MAX_PER_SLOT, A.WORLD.MAX_CHARS = 8, 160
local TOKEN = "aic_world"

local function s(x) return tostring(x == nil and "" or x) end
local function isSlot(slot) for _, k in ipairs(A.WORLD.SLOTS) do if k == slot then return true end end return false end

-- 288 (live 287): typographic quotes, dashes and the ellipsis read as their ASCII twins before the strip below - a model's
-- Kha'ak written with a curly apostrophe stays Kha'ak instead of losing it ("Khaak", "Zyarths highways").
-- 290 (live 289): gpt-oss writes compound words with a non-breaking hyphen (U+2011 -> "onceprosperous") and may space with no-break
-- spaces: every hyphen and dash U+2010-2015, apostrophe, quote and space of the family reads as its ASCII twin; a soft hyphen and
-- the zero-width marks are dropped.
local TYPO = { ["\226\128\152"] = "'", ["\226\128\153"] = "'", ["\226\128\155"] = "'", ["\226\128\178"] = "'",
               ["\226\128\156"] = '"', ["\226\128\157"] = '"', ["\226\128\158"] = '"', ["\226\128\179"] = '"',
               ["\226\128\166"] = "...", ["\226\128\175"] = " ", ["\194\160"] = " ", ["\194\173"] = "" }
local function plain(t)
    -- 294 (live 293: "cadence-no fluff"): a dash between words keeps its spaces; a hyphen inside a word stays bare
    return (s(t):gsub("\226\128[\144-\146]", "-"):gsub("\226\128[\147-\149]", " - "):gsub("\226\128[\128-\138]", " "):gsub("\226\128[\139-\141]", "")
        :gsub("\226\128[\152\153\155\156\157\158\166\175\178\179]", TYPO):gsub("\202\188", "'"):gsub("\194[\160\173]", TYPO))
end
-- pure: what is still beyond the game font after plain() - up to six sequences as hex, for the log (the next one is named, not guessed)
function A.WorldOddChars(text)
    local out, seen = {}, {}
    for seq in plain(text):gmatch("[\192-\247][\128-\191]*") do
        local hex = seq:gsub(".", function(ch) return string.format("%02X", ch:byte()) end)
        if not seen[hex] and #out < 6 then seen[hex] = true; out[#out + 1] = hex end
    end
    return table.concat(out, " ")
end
A.WorldPlainText = plain
-- pure: a rule as the player typed it -> the line kept (ASCII, one line, no brackets that would read as the game's own record),
-- or nil and why
function A.WorldRuleClean(text)
    local t = plain(text):gsub("[\r\n\t]", " "):gsub("[%[%]]", ""):gsub("[^\32-\126]", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if t == "" then return nil, "a rule needs words" end
    if #t > A.WORLD.MAX_CHARS then return nil, "one line of " .. A.WORLD.MAX_CHARS .. " letters at most" end
    return t
end

-- pure on a store table st = { rules = { [slot] = { { id, text, on } } }, seq }
function A.WorldRulesOf(st, slot)
    if type(st) ~= "table" or type(st.rules) ~= "table" then return {} end
    return type(st.rules[slot]) == "table" and st.rules[slot] or {}
end
function A.WorldRuleAddTo(st, slot, text)
    if not isSlot(slot) then return false, "no such slot" end
    local t, why = A.WorldRuleClean(text)
    if not t then return false, why end
    st.rules = type(st.rules) == "table" and st.rules or {}
    st.rules[slot] = type(st.rules[slot]) == "table" and st.rules[slot] or {}
    local list = st.rules[slot]
    if #list >= A.WORLD.MAX_PER_SLOT then return false, "eight rules a slot at most - remove one first" end
    for _, r in ipairs(list) do if s(r.text):lower() == t:lower() then return false, "that rule is already there" end end
    st.seq = (tonumber(st.seq) or 0) + 1
    list[#list + 1] = { id = "r" .. st.seq, text = t, on = true }
    return true
end
local function find(st, slot, id)
    for i, r in ipairs(A.WorldRulesOf(st, slot)) do if s(r.id) == s(id) then return i, r end end
end
function A.WorldRuleRemoveFrom(st, slot, id)
    local i = find(st, slot, id)
    if not i then return false end
    table.remove(st.rules[slot], i)
    return true
end
function A.WorldRuleToggleIn(st, slot, id)
    local _, r = find(st, slot, id)
    if not r then return false end
    r.on = not (r.on ~= false)
    return true
end
function A.WorldRuleEditIn(st, slot, id, text)
    local _, r = find(st, slot, id)
    if not r then return false, "that rule is gone" end
    local t, why = A.WorldRuleClean(text)
    if not t then return false, why end
    r.text = t
    return true
end

-- pure: the text one call of this slot adds - nil when the setting is OFF or no rule of the slot is on (so a game with no
-- rules sends exactly what it sent before)
-- slot may be one slot or a list of slots (an own officer's channel carries CONVERSATIONS and ORDERS_COMBAT in one block)
function A.WorldRulesText(st, slot, on)
    if on == false then return nil end
    local slots = (type(slot) == "table") and slot or { slot }
    local lines = {}
    for _, sl in ipairs(slots) do
        if isSlot(sl) then
            for _, r in ipairs(A.WorldRulesOf(st, sl)) do if r.on ~= false and s(r.text) ~= "" then lines[#lines + 1] = "- " .. s(r.text) end end
        end
    end
    if #lines == 0 then return nil end
    return " HOUSE RULES (the commander's own rules for how this galaxy tells its story; they never change dice, money, ships,"
        .. " orders or what the game reports - where one would, the game wins): " .. table.concat(lines, " ")
end

-- ---------------------------------------------------------------- the store (kept in the save), read once, written on change
A._world = A._world or { st = nil, loading = false }
function A.WorldEnsure(cb)
    if A._world.st then if cb then cb(A._world.st) end return end
    if A._world.loading or not A.LoadCard then return end
    A._world.loading = true
    A.LoadCard(TOKEN, function(card)
        A._world.loading = false
        A._world.st = (type(card) == "table") and card or { rules = {}, seq = 0 }
        A._world.st.rules = type(A._world.st.rules) == "table" and A._world.st.rules or {}
        local n = 0
        for _, k in ipairs(A.WORLD.SLOTS) do n = n + #A.WorldRulesOf(A._world.st, k) end
        local nf = (type(A._world.st.facts) == "table") and #A._world.st.facts or 0   -- 284
        local nc = (type(A._world.st.cmdr) == "table") and #A._world.st.cmdr or 0   -- 289
        log("WORLD read: " .. n .. " house rule(s), " .. nf .. " public fact(s), " .. nc .. " line(s) of your story")
        if tonumber(A.WORLD.leadersMode) == 2 and A.WorldLeadersAll then pcall(A.WorldLeadersAll, false) end   -- 293 ALL AT THE START
        if cb then cb(A._world.st) end
    end)
end
local function save(what)
    if A._world.st and A.StoreCard then A.StoreCard(TOKEN, A._world.st) end
    log("WORLD " .. what)
end
function A.WorldRuleAdd(slot, text)
    if not A._world.st then return false, "the house rules are still being read" end
    local ok, why = A.WorldRuleAddTo(A._world.st, slot, text)
    if ok then save("rule added to " .. s(slot) .. ": " .. s(text):sub(1, 80)) end
    return ok, why
end
function A.WorldRuleRemove(slot, id)
    if not A._world.st then return false end
    local ok = A.WorldRuleRemoveFrom(A._world.st, slot, id)
    if ok then save("rule removed from " .. s(slot)) end
    return ok
end
function A.WorldRuleToggle(slot, id)
    if not A._world.st then return false end
    local ok = A.WorldRuleToggleIn(A._world.st, slot, id)
    if ok then save("rule switched in " .. s(slot)) end
    return ok
end
function A.WorldRuleEdit(slot, id, text)
    if not A._world.st then return false, "the house rules are still being read" end
    local ok, why = A.WorldRuleEditIn(A._world.st, slot, id, text)
    if ok then save("rule edited in " .. s(slot)) end
    return ok, why
end
-- the provider's text for a call of this slot (T unused for now: every rule of the slot rides every call of it)
-- pure: is the person on this turn one of the commander's own crew? (real_facid, never ctx.faction - that is the player's own
-- name for his crew; memory: ctx-faction-is-the-players-own-name)
function A.WorldOwnCrew(T)
    local ctx = type(T) == "table" and T.ctx or nil
    if type(ctx) ~= "table" then return false end
    return tostring(ctx.real_facid or "") == "player" or tostring(ctx.npc_owned or "") == "1" or tostring(ctx.faction_id or "") == "player"
end
-- OWNCREW-RACE-1 (#206; a player's code edit on Nexus showed the gap, Ken 2026-12-08): your own crew were all "even-tempered"
-- and never told their race - the culture line is keyed by faction, and they are faction "player". The conversation open event
-- now carries the engine's race (md npc_race): own crew take their race's temperament and know what they are by birth. Everyone
-- else keeps their faction's. No setting: a repair of the culture line. A realm's TRADITIONS stay with the realm (politics).
A.WORLD.RACE_PEOPLE = { argon = "an Argon", boron = "a Boron", paranid = "a Paranid", split = "a Split", teladi = "a Teladi", terran = "a Terran" }
-- pure: ctx -> the race id ("split") of one of your own crew whose race has a culture | nil
function A.OwnCrewRace(ctx)
    if type(ctx) ~= "table" or not A.WorldOwnCrew({ ctx = ctx }) then return nil end
    local r = s(ctx.npc_race):lower()
    return A.WORLD.RACE_PEOPLE[r] and r or nil
end
-- pure: ctx -> "a Split" for one of your own crew | nil
function A.OwnCrewPeople(ctx) local r = A.OwnCrewRace(ctx); return r and A.WORLD.RACE_PEOPLE[r] or nil end
function A.WorldPromptFor(slot, T)
    if not A._world.st then return nil end   -- never a read in the middle of a prompt build: the load below asks once
    -- SETUP-1 ORDERS_COMBAT: your own officers answering you on the comms also carry the ORDERS AND COMBAT rules (batch 279)
    if slot == "CONVERSATIONS" and A.WorldOwnCrew(T) then slot = { "CONVERSATIONS", "ORDERS_COMBAT" } end
    return A.WorldRulesText(A._world.st, slot, A.WORLD.rulesOn ~= false)
end

-- whether a slot's calls carry the rules yet: the compiler's plan for that call lists the provider "world.rules" (the board's
-- SETUP-1 contract row). False until then - the page says so instead of promising.
local PLAN_OF = { CONVERSATIONS = "conversation", ORDERS_COMBAT = "conversation",   -- 279: own officers in a channel
                  STATEMENTS = "council", EVENTS = "news" }                                -- 300: the councils and the news
local HEARD_BY = { CONVERSATIONS = "world.rules", ORDERS_COMBAT = "world.rules", STATEMENTS = "council.rules", EVENTS = "news.rules" }
function A.WorldHeardIn(slot)
    local plan = PLAN_OF[slot] and type(A.PLANS) == "table" and A.PLANS[PLAN_OF[slot]] or nil
    if type(plan) ~= "table" then return false end
    for _, e in ipairs(plan) do if type(e) == "table" and e.r == HEARD_BY[slot] then return true end end
    return false
end

-- ================================================================ batch 300: FACTION STATEMENTS and GALAXY EVENTS are heard
-- DEC-103 ("they are injected into the matching LLM calls"). STATEMENTS ride every council sitting (aic_strategy.lua, the marked
-- council.rules hook): they shape how a council words its assessment and its public statement - never the move it picks, its
-- target or its sum. EVENTS ride the evening newscast and the vassals' political news (aic_mode_news.lua news.rules / pol.rules)
-- and the galaxy event writer (aic_uix.lua DynEventGenerate): they shape the telling, never the facts reported. Nil when the
-- setting is OFF or no rule of the slot is on, so a game with no rules sends exactly what it sent before.
-- SETTINGS SOCIAL > CONVERSATION "House rules" (s_worldRules -> A.WORLD.rulesOn), the same switch as every slot.
local HEARD_AT = {}
local function heardLog(slot, who, st)
    local k = slot .. "|" .. who
    local ok, now = pcall(function() return GetCurRealTime and tonumber(GetCurRealTime()) end)
    now = (ok and now) or 0
    if HEARD_AT[k] and now - HEARD_AT[k] < 600 then return end   -- one line per caller per ten minutes, never a flood
    HEARD_AT[k] = now
    local n = 0
    for _, r in ipairs(A.WorldRulesOf(st, slot)) do if r.on ~= false and s(r.text) ~= "" then n = n + 1 end end
    log("WORLD house rules heard: " .. slot .. " (" .. n .. " rule(s)) -> " .. who)
end
-- 301: who = "diplomacy" for a realm's envoy in faction-to-faction talks (aic_uix.lua OnDiploStatement, a marked CLAUDE line)
function A.WorldStatementsFor(fac, who)
    local st = A._world.st
    if not st then return nil end   -- never a read in the middle of a prompt build (the store is read when the file loads)
    local t = A.WorldRulesText(st, "STATEMENTS", A.WORLD.rulesOn ~= false)
    if not t then return nil end
    if who == "diplomacy" then
        heardLog("STATEMENTS", s(fac) .. " envoy in talks", st)
        return t .. " They shape how you word your statement - never your action, the change in relations or the force you choose."
    end
    heardLog("STATEMENTS", s(fac) .. " council", st)
    return t .. " They shape how your council words its assessment and its public statement - never which move you choose,"
        .. " its target or its sum."
end
local EVENT_WHO = { news = "the evening newscast", polevent = "a vassal's political news", dynevent = "the galaxy event writer",
                    referee = "the analyst of faction talks" }   -- 301: the referee's public update (aic_uix.lua DiploAnalyze)
function A.WorldEventsFor(who)
    local st = A._world.st
    if not st then return nil end
    local t = A.WorldRulesText(st, "EVENTS", A.WORLD.rulesOn ~= false)
    if not t then return nil end
    heardLog("EVENTS", EVENT_WHO[who] or s(who), st)
    return t .. " They shape how the story is told, never the facts it reports." .. ((who == "polevent") and "" or "\n")
end

-- ================================================================ slice 2 (batch 284): PUBLIC FACTS and TRADITIONS
-- Lore the commander writes (the approved World canvas): PUBLIC FACTS anyone may know, and each people's TRADITIONS - written
-- defaults until the commander edits them. Only lines that touch the turn are sent: a fact that names the speaker's realm or a
-- realm the commander names, or shares a word with the speaker's realm, sector or the commander's line (the speaker's realm
-- first, at most four); the speaker's own people's traditions and one named realm's (three each). Lore is not the game: where it
-- differs from the live state the game wins, and the text says so. Your own crew carry no people's traditions here.
-- SETTINGS SOCIAL > Conversation "Public facts and traditions" ON* / OFF (aic_tune.lua s_worldLore -> A.WORLD.loreOn).
-- The call that reads it: the conversation plan's "world.lore" (CLAUDE hook in aic_providers.lua).
if A.WORLD.loreOn == nil then A.WORLD.loreOn = true end
A.WORLD.MAX_FACTS, A.WORLD.MAX_TRAD, A.WORLD.SEND_FACTS, A.WORLD.SEND_TRAD = 12, 6, 4, 3
A.WORLD.REALMS = { "argon", "antigone", "alliance", "hatikvah", "teladi", "ministry", "paranid", "holyorder", "split", "freesplit",
    "fallensplit", "boron", "terran", "pioneers", "scaleplate", "buccaneers", "court", "yaki", "loanshark", "trinity" }
-- the written defaults: one custom each, how a people does things (never a rule of the game, never a fact about the live galaxy)
A.WORLD.TRAD_DEFAULT = {
    argon = { "Argon prize merit over birth: a title means nothing until it is earned." },
    antigone = { "Antigone keeps its own counsel - Argon's ally, never its province." },
    teladi = { "Profit is a virtue, and every bargain is a courtesy." },
    ministry = { "A contract is sacred to its last clause, and the Ministry reads every clause." },
    paranid = { "The number three is holy; solemn things are done in threes." },
    holyorder = { "The Pontifex's word is holy; doubting it aloud is heresy." },
    split = { "Strength earns respect; a Split who backs down loses face before the Patriarch." },
    freesplit = { "No Free Families Split bows to a Patriarch again." },
    court = { "Honour is won in combat; a refused challenge is a disgrace." },
    boron = { "Courtesy first: a Boron would rather talk than shoot." },
    terran = { "Terrans judge outsiders by deeds, not promises, and remember every slight to Earth." },
}
-- the words that name a realm in what the commander says (lower case). "split" alone would also match "free families split", so
-- the Zyarth are named by their Patriarch; "court" alone is an ordinary word, so the Curbs are named in full.
local ALIAS = { argon = { "argon" }, antigone = { "antigone" }, alliance = { "alliance of the word" }, hatikvah = { "hatikvah" },
    teladi = { "teladi" }, ministry = { "ministry of finance" }, paranid = { "paranid", "godrealm" }, holyorder = { "holy order", "pontifex" },
    split = { "zyarth", "patriarchy" }, freesplit = { "free families" }, fallensplit = { "fallen families" }, boron = { "boron" },
    terran = { "terran", "earth" }, pioneers = { "pioneers" }, scaleplate = { "scale plate" }, buccaneers = { "buccaneers" },
    court = { "court of curbs", "curbs" }, yaki = { "yaki" }, loanshark = { "vigor syndicate" }, trinity = { "realm of the trinity" } }
A.WORLD.ALIAS = ALIAS
local STOP = {}
for w in ("that this with from they their them have will into what when where which your about there every anyone never always"
    .. " only been were does than then some more most such also just like make made other each over after before because sells"
    .. " those these shall would could should while"):gmatch("%a+") do STOP[w] = true end

function A.WorldRealmName(id)
    id = s(id)
    local ok, n = pcall(function() return A.FactionName and A.FactionName(id) or id end)
    n = (ok and n and n ~= "") and tostring(n) or id
    if n == id and A.FactionReadable then local ok2, r = pcall(A.FactionReadable, id); if ok2 and r then n = r end end
    return n
end
local function isRealm(id) for _, k in ipairs(A.WORLD.REALMS) do if k == id then return true end end return false end
-- the written default as list rows (ids d1.., marked def) - shown until the commander changes that people's list
function A.WorldTradDefault(fac)
    local out = {}
    for i, t in ipairs(A.WORLD.TRAD_DEFAULT[s(fac)] or {}) do out[#out + 1] = { id = "d" .. i, text = t, on = true, def = true } end
    return out
end
-- pure: a list of the store by key - "FACTS" or "TRAD:<realm>"; a people never touched reads its written default
function A.WorldListOf(st, key)
    if type(st) ~= "table" then return {} end
    if key == "FACTS" then return type(st.facts) == "table" and st.facts or {} end
    if key == "GALAXY" then return type(st.galaxy) == "table" and st.galaxy or A.WorldGalaxyDefault() end   -- 286
    if key == "CMDR" then return type(st.cmdr) == "table" and st.cmdr or {} end   -- 289 YOUR COMMANDER (nothing ships)
    if key == "SECRETS" then return type(st.secrets) == "table" and st.secrets or {} end   -- 290 SECRETS (nothing ships)
    local lf, lk = s(key):match("^LEAD:([%w_]+):(%a+)$")   -- 293 a faction leader's section
    if lf then local L = type(st.leaders) == "table" and st.leaders[lf] or nil; return (type(L) == "table" and type(L.f) == "table" and type(L.f[lk]) == "table") and L.f[lk] or {} end
    local fac = s(key):match("^TRAD:(.+)$")
    if fac and isRealm(fac) then
        local t = type(st.trad) == "table" and st.trad[fac] or nil
        if type(t) == "table" then return t end
        return A.WorldTradDefault(fac)
    end
    return {}
end
local function listFor(st, key)   -- the list to change: a people's default becomes its own list on the first change
    if key == "FACTS" then st.facts = type(st.facts) == "table" and st.facts or {}; return st.facts, A.WORLD.MAX_FACTS end
    if key == "GALAXY" then st.galaxy = type(st.galaxy) == "table" and st.galaxy or A.WorldGalaxyDefault(); return st.galaxy, A.WORLD.MAX_GALAXY end   -- 286
    if key == "CMDR" then st.cmdr = type(st.cmdr) == "table" and st.cmdr or {}; return st.cmdr, A.WORLD.MAX_CMDR end   -- 289
    if key == "SECRETS" then st.secrets = type(st.secrets) == "table" and st.secrets or {}; return st.secrets, A.WORLD.MAX_SECRETS end   -- 290
    local lf, lk = s(key):match("^LEAD:([%w_]+):(%a+)$")   -- 293: only a leader who is drawn up has sections to change
    if lf then
        local L = type(st.leaders) == "table" and st.leaders[lf] or nil
        if type(L) ~= "table" or s(L.name) == "" then return nil end
        L.f = type(L.f) == "table" and L.f or {}
        L.f[lk] = type(L.f[lk]) == "table" and L.f[lk] or {}
        return L.f[lk], A.WORLD.MAX_LEAD_LINES
    end
    local fac = s(key):match("^TRAD:(.+)$")
    if not (fac and isRealm(fac)) then return nil end
    st.trad = type(st.trad) == "table" and st.trad or {}
    if type(st.trad[fac]) ~= "table" then st.trad[fac] = A.WorldTradDefault(fac) end
    return st.trad[fac], A.WORLD.MAX_TRAD
end
function A.WorldListAddTo(st, key, text)
    local list, max = listFor(st, key)
    if not list then return false, "no such list" end
    local t, why = A.WorldRuleClean(text)
    if not t then return false, (why == "a rule needs words") and "a line needs words" or why end
    if #list >= max then return false, max .. " lines at most - remove one first" end
    for _, r in ipairs(list) do if s(r.text):lower() == t:lower() then return false, "that line is already there" end end
    st.seq = (tonumber(st.seq) or 0) + 1
    list[#list + 1] = { id = ((key == "FACTS") and "f" or (key == "GALAXY") and "g" or (key == "CMDR") and "c" or (key == "SECRETS") and "x" or "t") .. st.seq, text = t, on = true }
    return true
end
local function findIn(st, key, id)
    local list = listFor(st, key)
    for i, r in ipairs(list or {}) do if s(r.id) == s(id) then return list, i, r end end
end
function A.WorldListRemoveFrom(st, key, id)
    local list, i = findIn(st, key, id)
    if not i then return false end
    table.remove(list, i)
    return true
end
function A.WorldListToggleIn(st, key, id)
    local _, _, r = findIn(st, key, id)
    if not r then return false end
    r.on = not (r.on ~= false)
    return true
end
function A.WorldListEditIn(st, key, id, text)
    local _, _, r = findIn(st, key, id)
    if not r then return false, "that line is gone" end
    local t, why = A.WorldRuleClean(text)
    if not t then return false, (why == "a rule needs words") and "a line needs words" or why end
    r.text, r.def = t, nil
    return true
end

local function words(text, into)
    for w in s(text):lower():gmatch("[%a']+") do if #w >= 4 and not STOP[w] then into[w] = true end end
    return into
end
-- pure: the realms a line names, in the list's order
function A.WorldRealmsNamed(text)
    local t, out = " " .. s(text):lower() .. " ", {}
    for _, id in ipairs(A.WORLD.REALMS) do
        for _, a in ipairs(ALIAS[id] or {}) do if t:find(a, 1, true) then out[#out + 1] = id; break end end
    end
    return out
end
-- pure: the lore one conversation turn carries, or nil (OFF, nothing touches the turn). who = { fac = the speaker's realm id (nil
-- for your own crew), name = its name, sector = where they are, text = the commander's line }
function A.WorldLoreText(st, who, on)
    if on == false or type(st) ~= "table" then return nil end
    who = type(who) == "table" and who or {}
    local fac = (who.fac and s(who.fac) ~= "" and ALIAS[s(who.fac)]) and s(who.fac) or nil
    local named = A.WorldRealmsNamed(who.text)
    local keys = {}
    words(who.name, keys); words(who.sector, keys); words(who.text, keys)
    local touch = {}   -- realms this turn is about: the speaker's and the ones the commander names
    if fac then touch[#touch + 1] = fac end
    for _, id in ipairs(named) do touch[#touch + 1] = id end
    local mine, other = {}, {}
    for _, f in ipairs(A.WorldListOf(st, "FACTS")) do
        local ft = s(f.text)
        if f.on ~= false and ft ~= "" then
            local low, own, hit = ft:lower(), false, false
            for _, id in ipairs(touch) do for _, a in ipairs(ALIAS[id] or {}) do if low:find(a, 1, true) then own = true end end end
            if not own then for w in pairs(words(ft, {})) do if keys[w] then hit = true end end end
            if own then mine[#mine + 1] = ft elseif hit then other[#other + 1] = ft end
        end
    end
    local facts = {}
    for _, t in ipairs(mine) do if #facts < A.WORLD.SEND_FACTS then facts[#facts + 1] = "- " .. t end end
    for _, t in ipairs(other) do if #facts < A.WORLD.SEND_FACTS then facts[#facts + 1] = "- " .. t end end
    local trad = {}
    local function addTrad(id, label)
        local n = 0
        for _, r in ipairs(A.WorldListOf(st, "TRAD:" .. id)) do
            if r.on ~= false and s(r.text) ~= "" and n < A.WORLD.SEND_TRAD then n = n + 1; trad[#trad + 1] = "- " .. label .. ": " .. s(r.text) end
        end
    end
    if fac then addTrad(fac, "your people") end
    for _, id in ipairs(named) do if id ~= fac then addTrad(id, A.WorldRealmName(id)); break end end
    if #facts == 0 and #trad == 0 then return nil end
    local out = " THE GALAXY AS THE COMMANDER WROTE IT (lore, not the game's live state - where they differ, the game wins):"
    if #facts > 0 then out = out .. " Public facts anyone may know: " .. table.concat(facts, " ") end
    if #trad > 0 then out = out .. " Traditions: " .. table.concat(trad, " ") end
    return out
end
-- the provider's text for this turn (the conversation plan's world.lore); never a read in the middle of a prompt build
function A.WorldLorePromptFor(T)
    if not A._world.st then return nil end
    local ctx = (type(T) == "table" and type(T.ctx) == "table") and T.ctx or {}
    local own = A.WorldOwnCrew(T)
    local fac = (not own) and s(ctx.real_facid) or nil
    return A.WorldLoreText(A._world.st, { fac = fac, name = (not own) and ctx.faction or nil, sector = ctx.psector or ctx.sector,
        text = type(T) == "table" and T.text or nil }, A.WORLD.loreOn ~= false)
end
-- the most this can add to one turn (the page's cost line): every fact and the longest people's traditions, capped as sent
function A.WorldLoreMax(st)
    local f, n = 0, 0
    for _, r in ipairs(A.WorldListOf(st, "FACTS")) do if r.on ~= false and n < A.WORLD.SEND_FACTS then n = n + 1; f = f + #s(r.text) + 3 end end
    local best = 0
    for _, id in ipairs(A.WORLD.REALMS) do
        local t, k = 0, 0
        for _, r in ipairs(A.WorldListOf(st, "TRAD:" .. id)) do if r.on ~= false and k < A.WORLD.SEND_TRAD then k = k + 1; t = t + #s(r.text) + 16 end end
        if t > best then best = t end
    end
    return math.floor((f + best * 2 + 120) / 4 + 0.5)
end
-- the store-level changes (kept in the save)
local function mineIfGalaxy(key, had)   -- 286/287: the FIRST change (the one that copies the written default) makes the
    -- galaxy yours; an edit to a list you already keep leaves the setting alone (USE MINE / USE THE DEFAULT decide). OFF stays OFF.
    if key == "GALAXY" and not had and tonumber(A.WORLD.galaxyMode) == 1 and A.WorldGalaxyUse then A.WorldGalaxyUse(2) end
end
local function keptGalaxy() return (A._world.st and type(A._world.st.galaxy) == "table") and true or false end
function A.WorldListAdd(key, text)
    if not A._world.st then return false, "the world is still being read" end
    local had = keptGalaxy()
    local ok, why = A.WorldListAddTo(A._world.st, key, text)
    if ok then save("line added to " .. s(key) .. ": " .. s(text):sub(1, 80)); mineIfGalaxy(key, had) end
    return ok, why
end
function A.WorldListRemove(key, id)
    if not A._world.st then return false end
    local had = keptGalaxy()
    local ok = A.WorldListRemoveFrom(A._world.st, key, id)
    if ok then save("line removed from " .. s(key)); mineIfGalaxy(key, had) end
    return ok
end
function A.WorldListToggle(key, id)
    if not A._world.st then return false end
    local had = keptGalaxy()
    local ok = A.WorldListToggleIn(A._world.st, key, id)
    if ok then save("line switched in " .. s(key)); mineIfGalaxy(key, had) end
    return ok
end
function A.WorldListEdit(key, id, text)
    if not A._world.st then return false, "the world is still being read" end
    local had = keptGalaxy()
    local ok, why = A.WorldListEditIn(A._world.st, key, id, text)
    if ok then save("line edited in " .. s(key)); mineIfGalaxy(key, had) end
    return ok, why
end
-- whether conversations carry the lore yet: the compiler's conversation plan lists "world.lore"
function A.WorldLoreHeard()
    local plan = type(A.PLANS) == "table" and A.PLANS.conversation or nil
    if type(plan) ~= "table" then return false end
    for _, e in ipairs(plan) do if type(e) == "table" and e.r == "world.lore" then return true end end
    return false
end

-- ================================================================ slice 3 (batch 286): THE GALAXY
-- What every character knows of the world, read before anyone speaks (the approved World canvas). A written default ships; the
-- commander may make it their own - the first ADD / EDIT / ON-OFF / REMOVE copies the default and switches the setting to YOURS.
-- SETTINGS SOCIAL > Conversation "The galaxy": WRITTEN DEFAULT* / YOURS / OFF (aic_tune.lua s_galaxy -> A.WORLD.galaxyMode 1/2/3).
-- Conversations read it (the plan's world.galaxy, CLAUDE hook in aic_providers.lua); councils and the news are later hooks. The live
-- game state (who owns what, who is at war) is read live and never written here; where they differ, the game wins.
A.WORLD.galaxyMode = tonumber(A.WORLD.galaxyMode) or 1
A.WORLD.MAX_GALAXY = 8
A.WORLD.GALAXY_DEFAULT = {
    "Many peoples share the jump-gate network: Argon, Teladi, Paranid, Split, Boron, Terrans and the free leagues.",
    "The Xenon are machines at war with all life. Nobody bargains with them.",
    "The Kha'ak are hive raiders whose nests hide in the dark between sectors.",
    "Trade keeps the sectors alive: every station buys what it lacks and sells what it makes.",
}
function A.WorldGalaxyDefault()
    local out = {}
    for i, t in ipairs(A.WORLD.GALAXY_DEFAULT) do out[#out + 1] = { id = "d" .. i, text = t, on = true, def = true } end
    return out
end
-- pure: the text a conversation carries, or nil (OFF, or every line switched off). mode 1 = the written default, 2 = yours
-- (the written default until you change a line), 3 = OFF
function A.WorldGalaxyText(st, mode)
    mode = tonumber(mode) or 1
    if mode == 3 then return nil end
    local rows = (mode == 2 and type(st) == "table" and type(st.galaxy) == "table") and st.galaxy or A.WorldGalaxyDefault()
    local lines = {}
    for _, r in ipairs(rows) do if r.on ~= false and s(r.text) ~= "" then lines[#lines + 1] = "- " .. s(r.text) end end
    if #lines == 0 then return nil end
    return " THE GALAXY (the setting of this story, as every character knows it; the live game state - who owns what, who is at war -"
        .. " wins where they differ): " .. table.concat(lines, " ")
end
function A.WorldGalaxyPromptFor(T)
    if not A._world.st then return nil end   -- never a read inside a prompt build; the store is read at UI load
    return A.WorldGalaxyText(A._world.st, A.WORLD.galaxyMode)
end
-- a change to the page makes the galaxy the commander's own: the setting follows (kept in the settings card)
function A.WorldGalaxyUse(mode)
    mode = tonumber(mode) or 1
    local ok = false
    if A.TuneSet then ok = pcall(A.TuneSet, "s_galaxy", mode) end
    A.WORLD.galaxyMode = mode
    log("WORLD the galaxy in use: " .. ((mode == 1) and "the written default" or (mode == 2) and "yours" or "OFF"))
    return ok
end
-- whether conversations carry it yet: the compiler's conversation plan lists "world.galaxy"
function A.WorldGalaxyHeard()
    local plan = type(A.PLANS) == "table" and A.PLANS.conversation or nil
    if type(plan) ~= "table" then return false end
    for _, e in ipairs(plan) do if type(e) == "table" and e.r == "world.galaxy" then return true end end
    return false
end

-- ================================================================ slice 3b (batch 287): GENERATE A DRAFT of the galaxy
-- The World canvas: "GENERATE A DRAFT - describe the galaxy you want in one line" -> THE DRAFT, not in use until you APPLY IT;
-- DISCARD drops it, and the written default stays one press away. One call, started by the commander: the governor's own
-- player lane (cat "conv", never held behind the galaxy's thinking). The draft lives in this session only; APPLY IT keeps it.
A.WORLD.GEN_LINES = 6
-- pure: the instruction for one draft - the X4 setting, one sentence a line, lore not the live state, never the commander
function A.WorldGalaxyGenPrompt(request, current)
    local cur = {}
    for _, r in ipairs(type(current) == "table" and current or {}) do if s(r.text) ~= "" then cur[#cur + 1] = "- " .. s(r.text) end end
    return "You write the setting notes for a living galaxy in the game X4: Foundations - the backdrop every character in it knows."
        .. " The peoples are the Argon, Antigone, Teladi, Ministry of Finance, Paranid, Holy Order, Split (Zyarth, Free Families,"
        .. " Court of Curbs), Boron, Terrans and Segaris, the Xenon machines and the Kha'ak; ships travel by jump gates and highways."
        .. " It is a far-future setting of starships, stations and sectors - no swords, castles, moons-as-kingdoms or magic."
        .. " Write between 3 and " .. A.WORLD.GEN_LINES .. " lines, one plain sentence each, under 150 letters, no numbers, no bullets,"
        .. " no quotes. Write about peoples, places, customs, rivalries and old history - never about the commander, never a fact the"
        .. " game itself decides (who owns a sector today, who is at war today, prices), and nothing that changes rules or money."
        .. ((#cur > 0) and (" The notes in use now: " .. table.concat(cur, " ")) or "")
        .. " The commander asks for: " .. s(request):sub(1, A.WORLD.MAX_CHARS)
end
-- pure: the model's reply -> the draft's rows (clean one-line rows, at most GEN_LINES; numbering, bullets and quotes dropped)
function A.WorldGalaxyParse(reply)
    local out = {}
    for raw in (s(reply) .. "\n"):gmatch("([^\n]*)\n") do
        local t = plain(raw):gsub("^%s*[%-%*%d%.%)]+%s*", ""):gsub('^"', ""):gsub('"$', "")
        local c = A.WorldRuleClean(t)
        if c and #c >= 12 and #out < A.WORLD.GEN_LINES then out[#out + 1] = { id = "n" .. (#out + 1), text = c, on = true } end
    end
    return out
end
A._galaxyGen = A._galaxyGen or { busy = false, draft = nil, ask = nil, msg = nil }
-- the commander's request -> one call; the draft arrives in A._galaxyGen.draft (never the store) and the page redraws
function A.WorldGalaxyGenerate(request)
    local G = A._galaxyGen
    local req = A.WorldRuleClean(request)
    if not req then G.msg = "describe the galaxy you want in one line first"; return false end
    if G.busy then G.msg = "a draft is already being written"; return false end
    if not A.SendDirect then G.msg = "the service is not running"; return false end
    local ticket = A.LlmAllow and A.LlmAllow("conv", { what = "galaxy draft", max_tokens = 420 }) or {}
    if ticket.held then G.msg = "the service is busy - try again in a moment"; return false end
    G.busy, G.msg, G.ask = true, nil, req
    local cur = A._world.st and A.WorldListOf(A._world.st, "GALAXY") or A.WorldGalaxyDefault()
    local ok = pcall(A.SendDirect, { { role = "system", content = A.WorldGalaxyGenPrompt(req, cur) } }, { max_tokens = 420, cat = "conv", ticket = ticket },
        function(okR, reply, _, errText)
            G.busy = false
            local odd = okR and A.WorldOddChars(reply) or ""
            if odd ~= "" then log("WORLD galaxy draft: characters the game font cannot show were dropped: " .. odd) end   -- 290
            local rows = okR and A.WorldGalaxyParse(reply) or {}
            if #rows == 0 then
                G.msg = "no usable draft came back" .. ((not okR and errText) and (" (" .. s(errText):sub(1, 80) .. ")") or "")
                log("WORLD galaxy draft: nothing usable")
            else
                G.draft = rows
                log("WORLD galaxy draft: " .. #rows .. " line(s) for '" .. req:sub(1, 60) .. "'")
            end
            if AIC_Hub_Menu and AIC_Hub_Menu.refresh and (AIC_Hub_Menu.tab == "WORLD" or AIC_Hub_Menu.tab == "SETUP") then pcall(AIC_Hub_Menu.refresh) end   -- 302 the briefing
        end)
    if not ok then G.busy = false; G.msg = "the request could not be sent"; if A.LlmRelease then A.LlmRelease(ticket) end end
    return ok
end
-- APPLY IT: the draft becomes the galaxy in use (YOURS), kept in the save; DISCARD drops it
function A.WorldGalaxyApply()
    local G = A._galaxyGen
    if not (A._world.st and type(G.draft) == "table" and #G.draft > 0) then return false end
    local rows = {}
    for i, r in ipairs(G.draft) do rows[#rows + 1] = { id = "a" .. i .. "_" .. ((tonumber(A._world.st.seq) or 0) + 1), text = r.text, on = true } end
    A._world.st.seq = (tonumber(A._world.st.seq) or 0) + 1
    A._world.st.galaxy = rows
    G.draft = nil
    save("galaxy draft applied: " .. #rows .. " line(s)")
    if A.WorldGalaxyUse then A.WorldGalaxyUse(2) end
    return true
end
function A.WorldGalaxyDiscard() A._galaxyGen.draft = nil; A._galaxyGen.msg = nil; return true end

-- ================================================================ slice 4 (batch 289): YOUR COMMANDER
-- The World canvas (Ken DEC-103: "your backstory and reputation, which NPCs know as far as word has travelled"): the commander's
-- own story, one line a row, ADD / EDIT / ON-OFF / REMOVE. Nothing ships by default - an empty page sends nothing.
-- How far word has travelled to a realm is read from owners that already exist, never invented:
--   YOUR WHOLE STORY   your own people; a realm whose standing with you is FRIENDLY or ALLIED (the engine relation, the DOSSIER's
--                      band); a realm where someone is on good terms with you (the initiative index, bond 25+ - DOSSIER "PEOPLE")
--   YOUR FIRST LINE    any other realm the engine says you know (IsFactionKnown - the realms on the DOSSIER ruler)
--   NOTHING            a realm you have not met; the Xenon and the Kha'ak, ever
-- SETTINGS SOCIAL > Conversation "Your story spreads": AS WORD TRAVELS* / EVERYONE KNOWS IT / OFF (aic_tune.lua s_cmdrStory ->
-- A.WORLD.cmdrMode 1/2/3). Conversations read it (the plan's world.cmdr, CLAUDE hook in aic_providers.lua).
A.WORLD.cmdrMode = tonumber(A.WORLD.cmdrMode) or 1
A.WORLD.MAX_CMDR = 6
local NEVER_HEAR = { xenon = true, khaak = true }
local function signed(v) v = tonumber(v) or 0; return ((v > 0) and "+" or "") .. v end
-- pure: how far the story has reached one realm. f = its HubFactions row (nil: not on the ruler), isKnown = the engine's word
-- that you know the realm, idx = the initiative index (fid realm name, tg name, b bond). -> "FULL" | "PART" | "NONE", and why
function A.WorldCmdrReach(fac, f, isKnown, idx, mode)
    mode, fac = tonumber(mode) or 1, s(fac)
    if mode == 3 then return "NONE", "your story is switched OFF" end
    if fac == "player" then return "FULL", "your own people" end
    if NEVER_HEAR[fac] then return "NONE", "and they never will" end
    if mode == 2 then return "FULL", "everyone knows it" end
    if type(f) ~= "table" or not isKnown then return "NONE", "you have not met them" end
    if f.word == "ALLIED" or f.word == "FRIENDLY" then return "FULL", "standing " .. signed(f.shown) end
    for _, e in ipairs(type(idx) == "table" and idx or {}) do
        if type(e) == "table" and s(e.fid) == s(f.name) and s(e.tg) ~= "" and (tonumber(e.b) or 0) >= 25 then
            return "FULL", s(e.tg) .. " is on good terms with you"
        end
    end
    return "PART", "they know your name"
end
-- pure: the text one conversation carries, or nil (NONE, OFF, nothing written, every line off). own = your own crew
function A.WorldCmdrText(st, reach, own)
    if reach ~= "FULL" and reach ~= "PART" then return nil end
    local lines = {}
    for _, r in ipairs(A.WorldListOf(st, "CMDR")) do if r.on ~= false and s(r.text) ~= "" then lines[#lines + 1] = s(r.text) end end
    if #lines == 0 then return nil end
    if reach == "PART" then
        return " THE COMMANDER YOU ARE SPEAKING TO - WHAT YOU HAVE HEARD OF THEM (word that reached your people; reputation, not proof): "
            .. lines[1] .. " Nothing more of their past has reached you - do not invent it."
    end
    return " THE COMMANDER YOU ARE SPEAKING TO - WHAT YOU KNOW OF THEM (" .. (own and "the commander you serve, as the crew knows them"
        or "their story as it reached your people; reputation, not proof") .. "): - " .. table.concat(lines, " - ")
        .. " That is all that has reached you - add no deeds, titles, offers or appointments of your own."   -- 290 (live 289)
end
-- the live reach of one realm (HubFactions, IsFactionKnown, the initiative index - all in memory; never a read)
function A.WorldCmdrReachNow(fac)
    fac = s(fac)
    local f, facs
    pcall(function() facs = A.HubFactions and A.HubFactions() end)
    for _, x in ipairs(type(facs) == "table" and facs or {}) do if type(x) == "table" and s(x.id) == fac then f = x end end
    local known = false
    if f then
        if type(IsFactionKnown) == "function" then local ok, k = pcall(IsFactionKnown, fac); known = ok and k == true
        else known = f.contact == true end
    end
    return A.WorldCmdrReach(fac, f, known, A._initIndex, A.WORLD.cmdrMode)
end
-- the provider's text for this turn (the conversation plan's world.cmdr); never a read in the middle of a prompt build
function A.WorldCmdrPromptFor(T)
    if not A._world.st then return nil end
    local own = A.WorldOwnCrew(T)
    local ctx = (type(T) == "table" and type(T.ctx) == "table") and T.ctx or {}
    local reach = A.WorldCmdrReachNow(own and "player" or s(ctx.real_facid))
    return A.WorldCmdrText(A._world.st, reach, own)
end
-- pure: the page's WHO HAS HEARD OF YOU - the realms you know, each with how far your story reached and why (whole story first,
-- then by standing); realms you have not met are only counted (fog of war), the Xenon and the Kha'ak never hear it
function A.WorldCmdrHeardBy(facs, known, idx, mode)
    local rows, n, never = {}, { FULL = 0, PART = 0, NONE = 0 }, 0
    for _, f in ipairs(type(facs) == "table" and facs or {}) do
        if type(f) == "table" then
            local id = s(f.id)
            local k
            if known then k = known(id) == true else k = f.contact == true end
            if NEVER_HEAR[id] then
            elseif not k then never = never + 1
            else
                local r, why = A.WorldCmdrReach(id, f, true, idx, mode)
                n[r] = n[r] + 1
                rows[#rows + 1] = { name = s(f.name), reach = r, why = why, val = tonumber(f.shown) or 0 }
            end
        end
    end
    local rank = { FULL = 1, PART = 2, NONE = 3 }
    table.sort(rows, function(a, b)
        if a.reach ~= b.reach then return rank[a.reach] < rank[b.reach] end
        if a.val ~= b.val then return a.val > b.val end
        return a.name < b.name
    end)
    return rows, n, never
end
-- the most one reply carries (the page's cost line): the whole story, as sent
function A.WorldCmdrMax(st)
    local t = 0
    for _, r in ipairs(A.WorldListOf(st, "CMDR")) do if r.on ~= false then t = t + #s(r.text) + 3 end end
    if t == 0 then return 0 end
    return math.floor((t + 110) / 4 + 0.5)
end
function A.WorldCmdrHeard()
    local plan = type(A.PLANS) == "table" and A.PLANS.conversation or nil
    if type(plan) ~= "table" then return false end
    for _, e in ipairs(plan) do if type(e) == "table" and e.r == "world.cmdr" then return true end end
    return false
end

-- ================================================================ slice 5 (batch 290): SECRETS
-- The World canvas: "SECRETS - classified, known only to those cleared; each line names who may know it". The commander's own
-- classified lore: each secret belongs to one realm (or your own fleet) and carries a marking - SECRET or TOP SECRET. A character
-- of that realm whose clearance reaches the marking knows it (the clearance owner: aic_clearance.lua - the prompt build's access
-- tier T.accTier is already the held clearance); nobody else does. Lore, not the game's live state, and never intelligence: it
-- never enters the intel trade, the broker or a report - a character may tell it, as their character would, and that is all.
-- SETTINGS POLITICAL > Espionage "Who may know a secret": BY CLEARANCE* / NOBODY (aic_tune.lua p_secrets -> A.WORLD.secretsMode 1/2).
-- Conversations read it (the plan's world.secrets, CLAUDE hook in aic_providers.lua).
A.WORLD.secretsMode = tonumber(A.WORLD.secretsMode) or 1   -- 1 BY CLEARANCE, 2 NOBODY
A.WORLD.MAX_SECRETS, A.WORLD.SEND_SECRETS = 12, 3
A.WORLD.MARKS = { [2] = "SECRET", [3] = "TOP SECRET" }
local TIER_LVL = { low = 1, med = 2, high = 3 }
-- pure: the secrets one speaker knows - their realm's ON secrets whose marking their clearance reaches (at most SEND_SECRETS,
-- the most classified first). fac = the speaker's realm id ("player" for your own crew), tier = their access tier
function A.WorldSecretsKnown(st, fac, tier, on)
    if on == false or type(st) ~= "table" or type(st.secrets) ~= "table" then return {} end
    fac = s(fac)
    local lvl = TIER_LVL[s(tier)] or 0
    if fac == "" or lvl < 2 then return {} end
    local out = {}
    for _, r in ipairs(st.secrets) do
        local need = tonumber(r.lvl) or 2
        if type(r) == "table" and r.on ~= false and s(r.fac) == fac and need <= lvl and s(r.text) ~= "" then out[#out + 1] = r end
    end
    table.sort(out, function(a, b) return (tonumber(a.lvl) or 2) > (tonumber(b.lvl) or 2) end)
    while #out > A.WORLD.SEND_SECRETS do table.remove(out) end
    return out
end
-- pure: the text for those secrets, or nil
-- own = your own crew: YOUR FLEET's secrets are the commander's own, so the commander is cleared for them (live 291: Commodore
-- Keppel refused her own commander "without proper clearance")
function A.WorldSecretsText(rows, own, trade)
    if type(rows) ~= "table" or #rows == 0 then return nil end
    local lines = {}
    for i, r in ipairs(rows) do
        lines[#lines + 1] = "- " .. (trade and ("(" .. i .. ") ") or "") .. "[" .. (A.WORLD.MARKS[tonumber(r.lvl) or 2] or "SECRET") .. "] " .. s(r.text)
    end
    local rule = own
        and (" These are the commander's own secrets and the commander is cleared for all of them: speak of them plainly with the"
            .. " commander when asked, and keep them from everyone else. Never add detail beyond the line.")
        or (" You are bound to keep these. Never volunteer one. Tell one only as your character would - to someone you trust, for a"
            .. " price, or under pressure - and otherwise deflect or deny. Never add detail beyond the line.")
    -- DEC-118 half 1: the receipt - a secret changes hands only when the dice let him win it this turn, and the field says which
    -- 525 (live 523: a PARTIAL bribe got the secret told in plain words while the receipt refused it): each tier is named
    local field = trade and (' The dice decide whether one changes hands this turn. Only when his persuasion, bribe, threat or deception'
        .. ' LANDED - a SUCCESS or EXCEPTIONAL - may you tell him one, and then also include "secret":<its number> in the JSON.'
        .. ' On PARTIAL let him sense there is something you are not saying, but give none of its substance and no "secret".'
        .. ' On a failure, or when he makes no such attempt, deflect or deny. Never otherwise.') or ""
    return " CLASSIFIED - WHAT YOUR CLEARANCE LETS YOU KNOW (the commander's lore of this galaxy, not the game's live state; the game"
        .. " wins where they differ): " .. table.concat(lines, " ") .. rule .. field
end
function A.WorldSecretsPromptFor(T)
    if type(T) == "table" then T.secretsOffered = nil end
    if not A._world.st or tonumber(A.WORLD.secretsMode) == 2 then return nil end
    local own = A.WorldOwnCrew(T)
    local fac = own and "player" or s(type(T) == "table" and T.viewerFac or "")
    local rows = A.WorldSecretsKnown(A._world.st, fac, type(T) == "table" and T.accTier or nil, true)
    local trade = (not own) and A.WorldSecretsTrading() and #rows > 0
    if trade and type(T) == "table" then T.secretsOffered = rows end   -- read by the step after the dice (WorldSecretAfterRoll)
    return A.WorldSecretsText(rows, own, trade)
end
-- pure: who may know one secret, in the page's words
function A.WorldSecretWho(r)
    local fac = s(type(r) == "table" and r.fac or "")
    local who = (fac == "player") and "your own officers" or (A.WorldRealmName(fac) .. "'s people")
    return (A.WORLD.MARKS[tonumber(r.lvl) or 2] or "SECRET") .. " - " .. who .. ((tonumber(r.lvl) == 3) and " cleared TOP SECRET" or " cleared SECRET or above")
end
-- the store-level change for a new secret: the realm and marking chosen on the page (the editor's NEXT SECRET row)
function A.WorldSecretAddTo(st, text, fac, lvl)
    local ok, why = A.WorldListAddTo(st, "SECRETS", text)
    if not ok then return false, why end
    local list = A.WorldListOf(st, "SECRETS")
    local r = list[#list]
    r.fac, r.lvl = s(fac) ~= "" and s(fac) or "player", (tonumber(lvl) == 3) and 3 or 2
    return true
end
function A.WorldSecretAdd(text, fac, lvl)
    if not A._world.st then return false, "the world is still being read" end
    local ok, why = A.WorldSecretAddTo(A._world.st, text, fac, lvl)
    if ok then save("secret added (" .. s(fac) .. ", " .. (A.WORLD.MARKS[tonumber(lvl) or 2] or "SECRET") .. "): " .. s(text):sub(1, 80)) end
    return ok, why
end
-- ================================================================ DEC-118 half 1 (Ken 2026-11-07): SECRETS CHANGE HANDS
-- A world secret passes to the commander only through this turn's receipted roll: the character names it by number in the "secret"
-- field (the offer above), and it is kept only when a persuasion, bribe, threat or deception LANDED this turn (SUCCESS or EXCEPTIONAL,
-- not held). Never inferred from prose; a reply that repeats a secret's words with no receipt logs "AIC SECRET slip" (measured, not
-- acted on). A secret you hold shows on INTEL > WHAT YOU KNOW with who told you, and weighs with that realm when you ask its
-- representative to carry a petition (aic_petitions PetitionCarryMerit: SECRET +10, TOP SECRET +15). Their realm learning of the leak
-- is half 2 (Codex, counter-intelligence) - not here. SETTINGS POLITICAL > ESPIONAGE "Secrets can change hands" ON* / OFF
-- (aic_tune.lua p_secretsTrade -> A.WORLD.secretsTrade 1/0): OFF = today's behaviour (no field offered, nothing kept, no weight).
if A.WORLD.secretsTrade == nil then A.WORLD.secretsTrade = 1 end
A.WORLD.SECRET_HAND = { persuade = true, bribe = true, threaten = true, deceive = true }
A.WORLD.SECRET_HOW = { persuade = "persuaded from", bribe = "bought from", threaten = "forced out of", deceive = "tricked out of" }
local function wnow() local ok, t = pcall(function() return GetCurTime and GetCurTime() end); return (ok and tonumber(t)) or 0 end
function A.WorldSecretsTrading() return tonumber(A.WORLD.secretsTrade) ~= 0 and tonumber(A.WORLD.secretsMode) ~= 2 end
function A.WorldSecretsHeld(st)
    st = st or A._world.st
    return (type(st) == "table" and type(st.held) == "table") and st.held or {}
end
-- the highest marking you hold of that realm (0 = none); with the setting OFF a held secret weighs nothing
function A.WorldSecretHeldFrom(fac, st)
    if not A.WorldSecretsTrading() then return 0 end
    local best = 0
    for _, h in ipairs(A.WorldSecretsHeld(st)) do if type(h) == "table" and s(h.fac) == s(fac) then best = math.max(best, tonumber(h.lvl) or 2) end end
    return best
end
-- pure: the receipt. offered = the secrets this turn's prompt carried; n = the field; tier = this turn's roll; last = _dndLast
-- { ci, tier, text, held }; text = the commander's line. -> the held record, or nil and why
function A.WorldSecretTake(st, offered, n, tier, last, text, who, t)
    n = tonumber(n)
    local r = (n and type(offered) == "table") and offered[n] or nil
    if type(r) ~= "table" then return nil, "the field names no secret they were told (" .. s(n) .. ")" end
    local ci = type(last) == "table" and s(last.ci) or ""
    if not (type(last) == "table" and s(last.text) == s(text) and not last.held and A.WORLD.SECRET_HAND[ci]
            and (s(tier) == "SUCCESS" or s(tier) == "EXCEPTIONAL")) then
        return nil, "no landed roll this turn (" .. ((s(tier) ~= "") and s(tier) or "no roll") .. ")"
    end
    st.held = type(st.held) == "table" and st.held or {}
    for _, h in ipairs(st.held) do if type(h) == "table" and s(h.text) == s(r.text) then return h, "already held" end end
    local rec = { id = s(r.id), text = s(r.text), fac = s(r.fac), lvl = tonumber(r.lvl) or 2, from = s(who), how = ci, t = tonumber(t) or 0 }
    st.held[#st.held + 1] = rec
    return rec
end
-- pure: the slip diagnostic - which offered secret a reply repeats (most of its long words) with no receipt, or nil
function A.WorldSecretSlip(reply, offered)
    local low = s(reply):lower()
    for i, r in ipairs(type(offered) == "table" and offered or {}) do
        local n, hit = 0, 0
        for w in s(type(r) == "table" and r.text or ""):lower():gmatch("%a%a%a%a%a%a+") do
            n = n + 1
            if low:find(w, 1, true) then hit = hit + 1 end
        end
        if n >= 2 and hit >= math.max(2, math.ceil(n * 0.6)) then return i end
    end
    return nil
end
-- the step after the dice (aic_uix.lua, CLAUDE AGENT-WAYS hook): keep the secret the receipt allows, tell him under the reply
function A.WorldSecretAfterRoll(raw, ctx, text, token, decode, tier, last, offered)
    if not A.WorldSecretsTrading() or type(offered) ~= "table" or #offered == 0 or not A._world.st then return nil end
    local obj = raw
    if type(raw) ~= "table" then
        if type(decode) ~= "function" then return nil end
        local ok, o = pcall(decode, tostring(raw or ""))
        obj = ok and o or nil
    end
    if type(obj) ~= "table" then return nil end
    local who = s(type(ctx) == "table" and ctx.target or "")
    if obj.secret == nil then
        local i = A.WorldSecretSlip(obj.reply or obj.message or "", offered)
        if i then log("AIC SECRET slip: " .. who .. "'s reply repeats secret (" .. i .. ") of " .. s(offered[i].fac) .. " with no handover - measured, not acted on") end
        return nil
    end
    local rec, why = A.WorldSecretTake(A._world.st, offered, obj.secret, tier, last, text, who, wnow())
    if not rec then log("AIC SECRET not handed over by " .. who .. " - " .. s(why)); return nil end
    if why == "already held" then log("AIC SECRET already held: " .. s(rec.fac) .. " (" .. who .. ")"); return rec end
    local mark = A.WORLD.MARKS[tonumber(rec.lvl) or 2] or "SECRET"
    save("secret handed over: " .. rec.fac .. " " .. mark .. " by " .. who .. " (" .. rec.how .. " " .. s(tier) .. ")")
    log("AIC SECRET handed over: " .. rec.fac .. " " .. mark .. " by " .. who .. " on a landed " .. rec.how .. " (" .. s(tier) .. ")")
    if A.ChanRecordAfterReply then
        local t = s(rec.text)
        if #t > 90 then t = t:sub(1, 87):gsub("%s+%S*$", "") .. "..." end
        pcall(A.ChanRecordAfterReply, ctx.target, "[Secret learned - " .. mark .. " of " .. A.WorldRealmName(rec.fac) .. ": \"" .. t .. "\" Told by " .. who .. ".]")
    end
    return rec
end
function A.WorldSecretsHeard()
    local plan = type(A.PLANS) == "table" and A.PLANS.conversation or nil
    if type(plan) ~= "table" then return false end
    for _, e in ipairs(plan) do if type(e) == "table" and e.r == "world.secrets" then return true end end
    return false
end

-- ================================================================ slice 6 (batch 293): FACTION LEADERS
-- The World canvas (Ken DEC-103: "an AI-generated personality per faction head, generated on first contact or all at once with
-- GENERATE ALL, shown, editable line by line, and used by the strategic councils and diplomacy"). A realm's council today speaks as
-- an institution (aic_strategy STRAT_LEADERS); a leader gives it a face: a name, a post and four short sections - PERSONALITY,
-- BACKSTORY, HOW THEY SPEAK, HOW THEY THINK - that the council reads when it decides and that its people mention when you talk.
-- Character, never news: a leader line names no ship, sum or war; the realm's facts and legal moves still bind every decision.
-- Drawn up by one call: ON FIRST CONTACT the first time you talk with someone of that realm (the councils' own budget, in the
-- background), DRAW UP / GENERATE ALL on the page (your own lane - you started it), ALL AT THE START when the world is read.
-- SETTINGS POLITICAL > COUNCILS "Faction leaders": ON FIRST CONTACT* / ALL AT THE START / OFF (aic_tune.lua p_leaders ->
-- A.WORLD.leadersMode 1/2/3). Readers: the council plan's council.leader (CLAUDE hook in aic_strategy.lua) and the conversation
-- plan's world.leader (CLAUDE hook in aic_providers.lua).
A.WORLD.leadersMode = tonumber(A.WORLD.leadersMode) or 1
A.WORLD.MAX_LEAD_LINES = 4
A.WORLD.LEAD_SECTIONS = { { k = "personality", t = "PERSONALITY" }, { k = "backstory", t = "BACKSTORY" },
                          { k = "speak", t = "HOW THEY SPEAK" }, { k = "think", t = "HOW THEY THINK" } }
local LEAD_KEY = { NAME = "name", POST = "post", PERSONALITY = "personality", BACKSTORY = "backstory", SPEAK = "speak",
                   ["HOW THEY SPEAK"] = "speak", THINK = "think", ["HOW THEY THINK"] = "think" }
function A.WorldLeaderOf(st, fac)
    if type(st) ~= "table" or type(st.leaders) ~= "table" then return nil end
    local L = st.leaders[s(fac)]
    return (type(L) == "table" and s(L.name) ~= "") and L or nil
end
-- 295 (live 294: GENERATE ALL gave "Krax Vorn" to two realms, three Selenes, three Vances): every call sees the names already
-- taken, and a clash is drawn again once. Titles are not names.
local TITLE_WORD = {}
for w in ("admiral president high chancellor consul pontifex venerable hierarch chairman chairwoman director patriarch matriarch"
    .. " king queen lord lady general marshal speaker elder chief prime minister governor captain commander overseer the of"):gmatch("%a+") do TITLE_WORD[w] = true end
function A.WorldLeaderNameWords(name)
    local out = {}
    for w in s(name):lower():gmatch("[%a']+") do if #w >= 3 and not TITLE_WORD[w] then out[#out + 1] = w end end
    return out
end
-- pure: the name words other realms' heads already use
function A.WorldLeaderTaken(st, except)
    local seen, out = {}, {}
    for fac, L in pairs(type(st) == "table" and type(st.leaders) == "table" and st.leaders or {}) do
        if fac ~= except and type(L) == "table" then
            for _, w in ipairs(A.WorldLeaderNameWords(L.name)) do if not seen[w] then seen[w] = true; out[#out + 1] = w end end
        end
    end
    table.sort(out)
    return out
end
-- pure: the first word of a new name another head already uses, or nil
function A.WorldLeaderClash(name, taken)
    local t, stem = {}, {}
    for _, w in ipairs(type(taken) == "table" and taken or {}) do t[w] = true; if #w >= 4 then stem[w:sub(1, 4)] = true end end
    for _, w in ipairs(A.WorldLeaderNameWords(name)) do
        if t[w] then return w end
        if #w >= 4 and stem[w:sub(1, 4)] then return w end   -- 297 (live 296): "Vornel" after "Vorn", "Vexor" after "Vexius"
    end
    return nil
end
-- 297 (live 296: the floor model's name pool is tiny - Vorn, Vornel, Vex, Vellin, Krax, Selene, Vance - and a list did not stop
-- it): the NAME comes from the culture's own tables, unique by word and stem; the model writes the character around it
A.WORLD.LEAD_CULTURE = { argon = "human", antigone = "human", hatikvah = "human", pioneers = "human", terran = "human", buccaneers = "human",
    loanshark = "human", yaki = "yaki", teladi = "teladi", ministry = "teladi", scaleplate = "teladi", paranid = "paranid", holyorder = "paranid",
    alliance = "paranid", trinity = "paranid", split = "split", freesplit = "split", fallensplit = "split", court = "split", boron = "boron" }
local NAMES = {
    human = { { "Aldric", "Bryn", "Casimir", "Delia", "Emrys", "Fiora", "Gideon", "Halvard", "Imogen", "Jareth", "Katya", "Leander", "Maren",
                "Nikolai", "Odette", "Perrin", "Rosalind", "Silas", "Theron", "Una", "Wystan", "Yelena", "Corwin", "Ottilie", "Ansel", "Brigid" },
              { "Ashcombe", "Blackwood", "Castellan", "Drummond", "Everhart", "Fairweather", "Greythorne", "Holloway", "Ironside", "Kestrel",
                "Lockhart", "Merriweather", "Northcott", "Oakhurst", "Pemberton", "Ravensworth", "Stanmore", "Thackeray", "Underhill", "Whitlock",
                "Abernathy", "Coldwater", "Harcourt", "Middlemarch" } },
    yaki = { { "Akane", "Daisuke", "Haruto", "Kaede", "Michiko", "Ryoichi", "Sayuri", "Tadashi", "Yukio", "Emiko", "Kenshin", "Natsuko" },
             { "Arakawa", "Fujimori", "Hoshino", "Kanzaki", "Morimoto", "Nagase", "Okuda", "Shimazu", "Tachibana", "Yamabuki", "Kurosawa" } },
    teladi = { { "Bo", "Fa", "Ke", "Lu", "Ni", "Po", "Sa", "Ta", "Te", "Zo", "Ru", "Mi" }, { "ra", "li", "de", "ka", "mi", "no", "pi", "ste", "ri", "ne" },
               { "os", "us", "eos", "ius", "is" } },
    paranid = { { "Xa", "Ith", "Pra", "Sev", "Ora", "Zeth", "Quo", "Thal", "Ae", "Myr", "Dal" }, { "aar", "en", "or", "ul", "ix", "ath", "ion" },
                { "Pravenis", "Ithorath", "Sevulix", "Oramenos", "Thalassar", "Quorrimax", "Aethenor", "Myrrhadon", "Daliorex", "Zethanis" } },
    split = { { "Chak", "Rhak", "Dzor", "Tchul", "Zhar", "Grukh", "Hzar", "Kurr", "Shrak", "Tzog", "Bhur", "Ghakk" },
              { "t'Rhul", "a'Dzen", "u'Khar", "o'Tsuk", "i'Gharr", "e'Zhul", "a'Kretch", "u'Morr" } },
    boron = { { "Ul", "Na", "Oe", "La", "Ri", "Mo", "Ae", "Lu", "Se", "Il" }, { "una", "ilo", "oro", "elle", "ira", "aen", "olu", "ime" } },
}
-- pure: one name in the realm's own culture that shares no word and no four-letter stem with another head's name
function A.WorldLeaderPickName(st, fac, tries)
    local taken = A.WorldLeaderTaken(st, fac)
    local c = A.WORLD.LEAD_CULTURE[s(fac)] or "human"
    local T = NAMES[c] or NAMES.human
    local seed = (tonumber(tries) or 0) * 7
    for ch in s(fac):gmatch(".") do seed = seed + ch:byte() end
    local function at(list, k) return list[(math.floor(k) % #list) + 1] end   -- LuaJIT (X4): no // operator
    local function d(k, n) return math.floor(k / n) end
    for i = 0, 400 do
        local k = seed + i * 13
        local name
        if c == "teladi" then name = at(T[1], k) .. at(T[2], d(k, 3)) .. at(T[3], d(k, 7))
        elseif c == "paranid" then name = at(T[1], k) .. at(T[2], d(k, 3)) .. " " .. at(T[3], d(k, 5))
        elseif c == "split" then name = at(T[1], k) .. " " .. at(T[1], d(k, 5) + 3) .. at(T[2], d(k, 3))
        elseif c == "boron" then name = at(T[1], k) .. at(T[2], d(k, 3)) .. " " .. at(T[1], d(k, 7) + 2) .. at(T[2], d(k, 11) + 1)
        else name = at(T[1], k) .. " " .. at(T[2], d(k, 3)) end
        if not A.WorldLeaderClash(name, taken) then
            local own, dup = {}, false   -- and not "Chak Chak..." - no word twice in one name
            -- (a 3-letter start twice reads as a stutter - "Myraar Myrrhadon" - and three vowels in a row as a typo - "Aeaar")
            for _, w in ipairs(A.WorldLeaderNameWords(name)) do if own[w:sub(1, 3)] then dup = true end; own[w:sub(1, 3)] = true end
            if not dup and not name:lower():find("[aeiou][aeiou][aeiou]") then return name end
        end
    end
    return nil
end
-- pure: the instruction that draws up one realm's head (taken = the name words other heads already use)
-- 296 (live 295: the floor model answered "Rax Vorn" twice with "vorn" in the list): the strongest lever is the first letter -
-- each draw is told the letter its name begins with, one no other head starts with (the retry gets the next one)
local INITIALS = "BDGHJKLMNPRSTVZ"
function A.WorldLeaderInitial(st, fac, tries)
    local used = {}
    for f, L in pairs(type(st) == "table" and type(st.leaders) == "table" and st.leaders or {}) do
        if f ~= fac and type(L) == "table" then
            local w = A.WorldLeaderNameWords(L.name)[1]
            if w then used[w:sub(1, 1):upper()] = true end
        end
    end
    local free = {}
    for c in INITIALS:gmatch(".") do if not used[c] then free[#free + 1] = c end end
    if #free == 0 then for c in INITIALS:gmatch(".") do free[#free + 1] = c end end
    local seed = 0
    for ch in s(fac):gmatch(".") do seed = seed + ch:byte() end
    return free[((seed + (tonumber(tries) or 0)) % #free) + 1]
end
function A.WorldLeaderGenPrompt(fac, taken, initial, given)
    local inst = (A.StratLeader and A.StratLeader(fac)) or A.WorldRealmName(fac)
    local temper = (A.CultureDescriptor and A.CultureDescriptor(fac)) or ""
    local tk = (type(taken) == "table" and #taken > 0 and s(given) == "")
        and (" Other realms' heads already use these names - use none of these words, first name or last: " .. table.concat(taken, ", ") .. ".") or ""
    local nm = (s(given) ~= "") and (" " .. s(given) .. " (their name is given - write it exactly as it is)")
        or (s(initial) ~= "" and (" (a new name; its first word begins with the letter " .. s(initial) .. ")") or "")
    return "You create the head of a realm in X4: Foundations, a far-future galaxy of starships, stations and jump gates." .. tk
        .. " The realm: " .. A.WorldRealmName(fac) .. " - " .. s(inst) .. "." .. ((s(temper) ~= "") and (" Its temperament: " .. s(temper) .. ".") or "")
        .. " Give its head a name that fits the people (Argon and Terran names are human; Teladi names are lizard-like and often end"
        .. " in -os or -us; Paranid names are long and formal; Split names are short and harsh; Boron names are soft and flowing),"
        .. " a title, and a character. Answer with these lines only, each one plain sentence under 140 letters:"
        .. " NAME: ..." .. nm .. " POST: ... PERSONALITY: ... PERSONALITY: ... BACKSTORY: ... BACKSTORY: ... SPEAK: (how they speak) THINK: (how"
        .. " they weigh a decision). Write the character, never the news: name no ship, no sum of money and no war that is going on now."
end
-- pure: the reply -> a leader { name, post, f = { personality, backstory, speak, think } as list rows }, or nil and why
function A.WorldLeaderParse(reply, given)
    local L = { f = { personality = {}, backstory = {}, speak = {}, think = {} } }
    if s(given) ~= "" then L.name = s(given) end   -- 297: the name came from the culture tables, not the model
    local text = plain(reply):gsub("%s+/%s+(%u[%u ]-%s*:)", "\n%1")   -- "NAME: x / POST: y" on one line
    for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
        local k, v = raw:match("^[%s%-%*#]*([%a][%a ]-)[%*%s]*:%s*%**%s*(.-)%s*$")
        local key = k and LEAD_KEY[k:upper()]
        local c = key and A.WorldRuleClean((v:gsub("^%*+", ""):gsub("%*+$", "")))
        if c then
            if key == "name" then L.name = L.name or c:sub(1, 60)
            elseif key == "post" then L.post = L.post or c:sub(1, 90)
            elseif #L.f[key] < A.WORLD.MAX_LEAD_LINES then L.f[key][#L.f[key] + 1] = { id = key:sub(1, 2) .. (#L.f[key] + 1), text = c, on = true } end
        end
    end
    -- 297 (live 296: "Brelan Vexor, Warden of the Fallen" over "He leads the exiled clans..."): a title riding on the NAME line
    -- becomes the post, and a sentence on the POST line becomes a personality line
    local title = s(L.name):match("^[^,]+,%s*(.+)$")
    if title and s(given) == "" then L.name = s(L.name):match("^([^,]+),") end
    local p = s(L.post)
    local SENT_WORD = { He = true, She = true, They = true, It = true, His = true, Her = true, Their = true }
    if p ~= "" and (SENT_WORD[p:match("^(%a+)") or ""] or select(2, p:gsub("%S+", "")) > 14) then
        if #L.f.personality < A.WORLD.MAX_LEAD_LINES then table.insert(L.f.personality, 1, { id = "pe0", text = p, on = true }) end
        L.post = nil
    end
    if s(L.post) == "" then L.post = title end
    if not L.name or #L.f.personality == 0 then return nil, "no leader in the reply" end
    return L
end
local function secText(L, k)
    local t = {}
    for _, r in ipairs((type(L.f) == "table" and L.f[k]) or {}) do if r.on ~= false and s(r.text) ~= "" then t[#t + 1] = s(r.text) end end
    return table.concat(t, " ")
end
-- pure: what the realm's council reads (nil: OFF, or no leader yet - the council decides by its temperament, as before)
function A.WorldLeaderCouncilText(st, fac, mode)
    if tonumber(mode) == 3 then return nil end
    local L = A.WorldLeaderOf(st, fac)
    if not L then return nil end
    local out = " THE HEAD OF THIS COUNCIL IS YOU: " .. s(L.name) .. ", " .. ((s(L.post) ~= "") and s(L.post) or "head of the realm") .. "."
    local p, b, th, sp = secText(L, "personality"), secText(L, "backstory"), secText(L, "think"), secText(L, "speak")
    if p ~= "" then out = out .. " Your character: " .. p end
    if b ~= "" then out = out .. " Your past: " .. b end
    if th ~= "" then out = out .. " How you weigh a decision: " .. th end
    if sp ~= "" then out = out .. " Your public statement is in your own voice: " .. sp end
    return out .. " Your character colours the decision; the realm's facts and the legal moves still bind it."
end
-- pure: one line for a conversation with that realm's people (nil: OFF, your own crew, no leader yet)
function A.WorldLeaderConvText(st, fac, mode, own)
    if tonumber(mode) == 3 or own then return nil end
    local L = A.WorldLeaderOf(st, fac)
    if not L then   -- 294 (live 293): on first contact the reply came before the head was drawn up and the speaker invented one
        -- ("High Chancellor Selene Varr"), then held to it when the real name arrived - nothing is named until the head exists
        return " YOUR REALM'S LEADER: you do not name them in this conversation yet - if asked who leads you, speak of your council and"
            .. " your leadership, and never invent a name, a title or a different way your realm is ruled."   -- 301
    end
    local first = (L.f and L.f.personality and L.f.personality[1] and L.f.personality[1].on ~= false) and (" - " .. s(L.f.personality[1].text)) or ""
    return " YOUR REALM'S LEADER: " .. s(L.name) .. ", " .. ((s(L.post) ~= "") and s(L.post) or "head of your realm") .. first
        .. " Speak of them as their people would."
end
A._leaderGen = A._leaderGen or { busy = {}, queue = {}, msg = nil }
-- one call draws up one realm's head; byYou: started on the page (your own lane), else first contact or the start (the councils' budget)
-- replace: DRAW UP AGAIN on the page (the head is swapped only when the new one arrives); tries: 1 on the clash retry
function A.WorldLeaderGenerate(fac, byYou, replace, tries)
    local G = A._leaderGen
    fac = s(fac)
    if not A._world.st or not isRealm(fac) or (A.WorldLeaderOf(A._world.st, fac) and not replace) or G.busy[fac] or not A.SendDirect then return false end
    local taken = A.WorldLeaderTaken(A._world.st, fac)
    local given = A.WorldLeaderPickName(A._world.st, fac, tries)   -- 297: the name from the culture tables (nil: tables exhausted - the model names them)
    local ticket
    if byYou then ticket = A.LlmAllow and A.LlmAllow("conv", { what = "faction leader " .. fac, max_tokens = 420 }) or {}
    else ticket = A.LlmAllow and A.LlmAllow("councils", { what = "faction leader " .. fac, max_tokens = 420 }) or {} end
    if ticket.held then G.msg = "the service is busy - try again in a moment"; return false end
    G.busy[fac], G.msg = true, nil
    local function done(okR, reply, _, errText)
        G.busy[fac] = nil
        local L, why = nil, errText
        if okR then L, why = A.WorldLeaderParse(reply, given) end
        local clash = L and A.WorldLeaderClash(L.name, A.WorldLeaderTaken(A._world.st, fac))
        if clash and (tonumber(tries) or 0) < 1 then   -- 295: the name is taken - drawn again once, the queue waits for it
            log("WORLD leader for " .. fac .. ": '" .. s(L.name) .. "' clashes on '" .. clash .. "' - drawn again")
            if A.WorldLeaderGenerate(fac, byYou, replace, 1) then return end
        elseif clash then   -- 296: a name that still clashes is never kept - a redraw keeps the old head, a first draw waits
            log("WORLD leader for " .. fac .. ": '" .. s(L.name) .. "' still clashes on '" .. clash .. "' - not kept")
            G.msg = "no fresh name came back for " .. A.WorldRealmName(fac) .. " - try again"
            L = nil
        end
        if L and A._world.st then
            if s(L.post) == "" then L.post = "Head of " .. A.WorldRealmName(fac) end   -- 298 (live 297: a POST sentence moved out left it blank)
            L.how = (replace and "drawn up again by you") or (byYou and "drawn up by you") or ((tonumber(A.WORLD.leadersMode) == 2) and "drawn up at the start" or "drawn up on first contact")
            local okT, tt = pcall(function() return A.GameSeconds and A.GameSeconds() end)
            L.t = (okT and tonumber(tt)) or 0
            A._world.st.leaders = type(A._world.st.leaders) == "table" and A._world.st.leaders or {}
            A._world.st.leaders[fac] = L
            save("leader drawn up for " .. fac .. ": " .. s(L.name))
        else
            G.msg = "no leader came back for " .. A.WorldRealmName(fac)
            log("WORLD leader: nothing usable for " .. fac .. " (" .. s(why):sub(1, 80) .. ")")
        end
        local nxt = table.remove(G.queue, 1)   -- GENERATE ALL / ALL AT THE START: the next realm, one call at a time
        if nxt then A.WorldLeaderGenerate(nxt.fac, nxt.byYou) end
        if AIC_Hub_Menu and AIC_Hub_Menu.refresh and AIC_Hub_Menu.tab == "WORLD" then pcall(AIC_Hub_Menu.refresh) end
    end
    local msgs = { { role = "system", content = A.WorldLeaderGenPrompt(fac, taken, A.WorldLeaderInitial(A._world.st, fac, tries), given) } }
    local ok
    if byYou then ok = pcall(A.SendDirect, msgs, { max_tokens = 420, cat = "conv", ticket = ticket }, done)
    else ok = pcall(A.SendDirect, msgs, { max_tokens = 420, cat = "councils", ticket = ticket, bg = true }, function(okR, reply, x, errText)
        -- held by the councils' budget: nobody thought - nothing kept, nothing counted, the background queue waits for another day
        if A.LlmHeld and A.LlmHeld(errText) then G.busy[fac] = nil; G.queue = {}; log("WORLD leader for " .. fac .. ": held by the councils' budget"); return end
        done(okR, reply, x, errText)
    end) end
    if not ok then G.busy[fac] = nil; if A.LlmRelease then A.LlmRelease(ticket) end end
    return ok
end
-- every realm without a head, one call at a time (GENERATE ALL by you, or ALL AT THE START)
function A.WorldLeadersAll(byYou)
    local G = A._leaderGen
    if not A._world.st then return false end
    local first
    for _, fac in ipairs(A.WORLD.REALMS) do
        if not A.WorldLeaderOf(A._world.st, fac) and not G.busy[fac] then
            if not first then first = fac else G.queue[#G.queue + 1] = { fac = fac, byYou = byYou } end
        end
    end
    return first and A.WorldLeaderGenerate(first, byYou) or false
end
function A.WorldLeaderCount(st)
    local n = 0
    for _, fac in ipairs(A.WORLD.REALMS) do if A.WorldLeaderOf(st, fac) then n = n + 1 end end
    return n, #A.WORLD.REALMS
end
-- the readers (never a read inside a prompt build; ON FIRST CONTACT starts the one call in the background)
function A.WorldLeaderCouncilFor(fac)
    if not A._world.st then return nil end
    return A.WorldLeaderCouncilText(A._world.st, fac, A.WORLD.leadersMode)
end
function A.WorldLeaderPromptFor(T)
    if not A._world.st or tonumber(A.WORLD.leadersMode) == 3 then return nil end
    local own = A.WorldOwnCrew(T)
    local fac = s((type(T) == "table" and type(T.ctx) == "table") and T.ctx.real_facid or "")
    if own or not isRealm(fac) then return nil end   -- 294: a civilian trader or a Xenon has no realm head to speak of
    if not A.WorldLeaderOf(A._world.st, fac) and tonumber(A.WORLD.leadersMode) == 1 then
        A.WorldLeaderGenerate(fac, false)   -- first contact: drawn up now, heard from the next reply on
    end
    return A.WorldLeaderConvText(A._world.st, fac, A.WORLD.leadersMode, own)
end
function A.WorldLeaderHeard()
    local plan = type(A.PLANS) == "table" and A.PLANS.council or nil
    if type(plan) ~= "table" then return false end
    for _, e in ipairs(plan) do if type(e) == "table" and e.r == "council.leader" then return true end end
    return false
end

-- read once at UI load, so a conversation after /reloadui or a game load carries the rules without opening the WORLD tab
if A.LoadCard and not A._world.st then pcall(A.WorldEnsure) end

log("aic_world.lua loaded")
