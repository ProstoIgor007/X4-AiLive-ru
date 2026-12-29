-- aic_bulletin.lua - 564 THE LOGBOOK SAYS WHY (Ken 2026-11-12, reading the Logbook: "these summaries are just scripted ... very
-- bland ... There needs to be a why, an LLM should be talking about this, not a script saying X equals Y ... it takes me out of
-- the experience"). CLAUDE (Codex paused).
-- What existed: when two realms' standing changed, the galaxy pulse (md/ai_influence_galaxynews.xml) wrote one of four fixed
-- lines - "WAR DECLARED / Relations between A and B have collapsed into open war", "Trade Disruption / Commercial traffic ... is
-- collapsing" (a consequence nothing measured), "Peace / The war between A and B has ended", "Diplomatic Shift / Relations ...
-- shifted from x to y" - while the reason was already on record elsewhere: the ruler's own PROCLAMATION (aic_proclaim.lua), the
-- council's public statement and the acts between the two realms in the world ledger.
-- Now the pulse hands the change to this file down the existing voiced-notice road (CODEX VOICE-ALL: md Voice_hud_queue ->
-- AIChat.voice_hud -> A.Voice -> voice_hud_ready -> the logbook entry), and the entry is, in this order:
--   1. the ruler has proclaimed it and its word has reached you -> the observation, then the ruler quoted (no call);
--   2. else, the public record between the two realms          -> the GNN desk tells what led to it, from those records only;
--   3. nothing on record                                         -> the desk says neither side has given its reasons. Never invented.
-- The exact observation sentence always comes first, and the wire drops any reply that does not start with it for the plain line.
-- The invented "Trade Disruption" line is written only in PLAIN.
-- SETTINGS > SOCIAL > THE PRESS "War and peace in the logbook" WITH THE REASON* / PLAIN (as before) / OFF
-- (s_bulletin -> A.BULLETIN.mode 2 / 1 / 0). Calls are "voices" (the governor), as every voiced notice. Gate: bulletingate. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][BULLETIN] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.BULLETIN = A.BULLETIN or {}
if A.BULLETIN.mode == nil then A.BULLETIN.mode = 2 end
-- procAge: a proclamation explains a change for two game hours; hours: the public record looked back over (the ledger's clock is
-- game hours); facts: at most this many records; quote: characters of the ruler's words
A.BULLETIN_K = { procAge = 7200, hours = 12, facts = 4, quote = 420 }
local K = A.BULLETIN_K
-- the families the pulse sends (md) -> the change they tell
local FAMILY = { war_declared = "war", peace_made = "peace", diplo_shift = "shift", war_trade = "trade" }
A.BULLETIN_FAMILY = FAMILY
local ROLE = {
    war = "a newsroom editor reporting that two realms are now at war",
    peace = "a newsroom editor reporting that a war between two realms has ended",
    shift = "a newsroom editor reporting a confirmed change in how two realms stand with each other",
}
local TITLE = { war = "WAR DECLARED", peace = "Peace", shift = "Diplomatic Shift", trade = "Trade Disruption" }
-- which proclaimed moves explain which change (shift: any public move between the two)
local EXPLAINS = { war = { declare_war = true }, peace = { accept_peace = true, surrender = true } }

-- ---------------------------------------------------------------- pure (bulletingate)
-- "argon~holyorder" -> "argon", "holyorder" (ids only; anything else is no pair)
function A.BulletinPair(meta)
    local a, b = s(meta):match("^([%w_]+)~([%w_]+)$")
    return a, b
end
-- the newest proclamation that explains this change between the two realms: its words exist, it is recent, it has reached you
function A.BulletinProclaimed(change, af, bf, procs, tn, age)
    if s(af) == "" or s(bf) == "" then return nil end
    local want = EXPLAINS[s(change)]
    tn, age = tonumber(tn) or 0, tonumber(age) or K.procAge
    for i = #(type(procs) == "table" and procs or {}), 1, -1 do
        local p = procs[i]
        if type(p) == "table" and s(p.words) ~= "" then
            local pair = (s(p.fac) == s(af) and s(p.target) == s(bf)) or (s(p.fac) == s(bf) and s(p.target) == s(af))
            local heard = (not p.far) or p.ht ~= nil   -- aic_proclaim.lua A.ProclaimHeard: with Comms range ON its word takes time
            if pair and heard and (want == nil or want[s(p.kind)]) and (tn - (tonumber(p.t) or -1e18)) <= age then return p end
        end
    end
    return nil
end
-- whole sentences of the ruler's words, at most n characters (one long sentence is cut at a word, with "...")
function A.BulletinQuote(words, n)
    n = tonumber(n) or K.quote
    local w = s(words):gsub("%s+", " ")
    w = w:gsub("^%s+", ""):gsub("%s+$", "")
    w = w:gsub('^"', ""):gsub('"$', "")
    if #w <= n then return w end
    local out = ""
    for sent in w:gmatch("[^%.!%?]+[%.!%?]+") do
        local piece = sent:gsub("^%s+", "")
        local nextOut = (out == "") and piece or (out .. " " .. piece)
        if #nextOut > n then break end
        out = nextOut
    end
    if out ~= "" then return out end
    local cut = w:sub(1, n)
    cut = cut:match("^(.*)%s+%S*$") or cut
    return cut .. "..."
end
-- who speaks, as the logbook names them: "Name, Post of Realm" / "Name of Realm" / "The council of Realm"
function A.BulletinSpeaker(p)
    local realm, leader, post = s(p.realm), s(p.leader), s(p.post)
    if leader == "" then return "The council of " .. realm end
    if post == "" then return leader .. " of " .. realm end
    local line = A.ProclaimPostLine and A.ProclaimPostLine(post, realm) or (post .. " - " .. realm)
    return leader .. ", " .. line
end
-- the entry when the ruler has proclaimed it: the observation, then the ruler's own words
function A.BulletinProclaimLine(p, plain)
    return s(plain) .. " " .. A.BulletinSpeaker(p) .. ": \"" .. A.BulletinQuote(p.words, K.quote) .. "\""
end
-- the public record between the two realms, oldest first: a council's own public words, and acts told as a sentence. Only what
-- the press may print (A.PressPublic), never an invented story (A.WorldEventIsModel), never the bare change itself.
function A.BulletinCause(evts, af, bf, hourNow, hours, max)
    local out = {}
    if s(af) == "" or s(bf) == "" then return out end
    hourNow, hours, max = tonumber(hourNow) or 0, tonumber(hours) or K.hours, tonumber(max) or K.facts
    for i = #(type(evts) == "table" and evts or {}), 1, -1 do
        if #out >= max then break end
        local e = evts[i]
        if type(e) == "table" and (hourNow - (tonumber(e.d) or 0)) <= hours then
            local ea, eb = s(e.af), s(e.bf)
            local pair = (ea == s(af) and eb == s(bf)) or (ea == s(bf) and eb == s(af))
            local public = (not A.PressPublic) or A.PressPublic(e) == "public"
            local invented = A.WorldEventIsModel and A.WorldEventIsModel(e)
            if pair and public and not invented then
                local st, to = s(e.st), s(e.to)
                local fact
                if st ~= "" then
                    fact = s(e.a) .. " said publicly: \"" .. st .. "\""
                elseif to:find(" ", 1, true) and #to >= 20 then
                    fact = to
                end
                if fact then
                    if A.PressYou then local ok, y = pcall(A.PressYou, fact); if ok and s(y) ~= "" then fact = s(y) end end
                    local dup = false
                    for _, f in ipairs(out) do if f == fact then dup = true end end
                    if not dup then out[#out + 1] = fact end
                end
            end
        end
    end
    local rev = {}
    for i = #out, 1, -1 do rev[#rev + 1] = out[i] end
    return rev
end
-- what the wire does with one change. mode = the setting; plain = the pulse's observation sentence.
-- -> { drop = true } (write nothing) | { plain = true } (the fixed line, as before) | { line = <entry, no call> }
--  | { voice = true, title, role, facts = { ... }, brief } (one voiced bulletin; its reply must start with the observation)
function A.BulletinPlan(family, plain, meta, mode, procs, evts, tn, hourNow)
    local change = FAMILY[s(family)]
    if not change then return nil end
    mode = tonumber(mode) or 2
    if mode <= 0 then return { drop = true } end
    if change == "trade" then return (mode == 1) and { plain = true } or { drop = true } end   -- a consequence nothing measured
    if mode == 1 then return { plain = true } end
    local af, bf = A.BulletinPair(meta)
    local p = A.BulletinProclaimed(change, af, bf, procs, tn, K.procAge)
    if p then return { line = A.BulletinProclaimLine(p, plain), by = s(p.id) } end
    local cause = A.BulletinCause(evts, af, bf, hourNow, K.hours, K.facts)
    local facts = { s(plain) }
    local brief
    if #cause > 0 then
        facts[#facts + 1] = "ON THE PUBLIC RECORD between the two realms before this, oldest first (the only causes you may give):"
        for _, f in ipairs(cause) do facts[#facts + 1] = f end
        brief = "Start with the exact observation sentence. Then tell the galaxy what led to it, using ONLY the records given to you,"
            .. " in the order they happened. Give no cause, motive or consequence that is not in them."
    else
        brief = "Start with the exact observation sentence. Then say plainly that neither side has given its reasons publicly."
            .. " Give no cause, motive or consequence of your own."
    end
    return { voice = true, title = TITLE[change], role = ROLE[change], facts = facts, brief = brief, causes = #cause }
end

-- ---------------------------------------------------------------- live
-- the wire's question (aic_uix.lua "AIChat.voice_hud"): nil = not a bulletin family
function A.BulletinPlanNow(family, plain, meta)
    if not FAMILY[s(family)] then return nil end
    local tn = 0
    pcall(function() tn = (GetCurTime and tonumber(GetCurTime())) or 0 end)
    local hourNow = 0
    pcall(function() hourNow = (A.GameDay and tonumber(A.GameDay())) or 0 end)
    local procs = (type(A._proc) == "table" and type(A._proc.list) == "table") and A._proc.list or {}
    local ok, plan = pcall(A.BulletinPlan, family, plain, meta, A.BULLETIN.mode, procs, A._worldEvents or {}, tn, hourNow)
    if not ok then log("plan failed for " .. s(family) .. ": " .. s(plan)); return { plain = true } end
    if type(plan) == "table" then
        log(s(family) .. " [" .. s(meta) .. "] -> " .. (plan.drop and "not written (the setting)" or plan.plain and "the plain line (the setting)"
            or plan.line and ("the ruler's proclamation " .. s(plan.by)) or ("the desk, " .. s(plan.causes) .. " record(s) of cause")))
    end
    return plan
end

-- ---------------------------------------------------------------- 566 RUN NOW (DEBUG, behind Test commands)
-- pure: the newest war or peace the PULSE recorded (its own form: to = the standing; no council statement), with both realm ids
function A.BulletinNewest(evts)
    for i = #(type(evts) == "table" and evts or {}), 1, -1 do
        local e = evts[i]
        if type(e) == "table" and s(e.af) ~= "" and s(e.bf) ~= "" and s(e.st) == "" then
            local k, to = s(e.k), s(e.to)
            if (k == "war" and to == "war") or (k == "peace" and to ~= "" and not to:find("[_%s]")) then return e end
        end
    end
    return nil
end
-- live: that change is told again down the same road (md On_bulletin_again -> Voice_hud_queue). The schedule is forced, never the
-- outcome: what the entry says is decided now, from what is on record now.
function A.BulletinRunNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if tonumber(A.BULLETIN.mode) == 0 then return false, "War and peace in the logbook is OFF (SETTINGS > SOCIAL > THE PRESS)" end
    local e = A.BulletinNewest(A._worldEvents or {})
    if not e then return false, "no war or peace is on the world record yet" end
    if type(AddUITriggeredEvent) ~= "function" then return false, "the request could not be raised" end
    local ok = pcall(AddUITriggeredEvent, "ai_influence", "bulletin_again", { kind = s(e.k), af = s(e.af), bf = s(e.bf), to = s(e.to) })
    log("DEBUG RUN NOW: the newest " .. s(e.k) .. " on record (" .. s(e.af) .. " / " .. s(e.bf) .. ") is told again")
    return ok, ok and ("the " .. s(e.k) .. " between " .. s(e.a) .. " and " .. s(e.b) .. " is being told again - see the logbook") or "the request could not be raised"
end

log("aic_bulletin.lua loaded (" .. ((tonumber(A.BULLETIN.mode) == 2) and "with the reason" or (tonumber(A.BULLETIN.mode) == 1) and "plain" or "off") .. ")")
