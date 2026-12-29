-- aic_mandate.lua - STALE-MANDATE AWARENESS (#547, GH #2 / SPEC-412 enhancement 5).
--
-- "Eleven days on, the front has moved and HE brings it up." The plan review now knows how old the officer's mission
-- is (engine time since the mandate was issued, sent by MD). Past STALE_MIN he is asked, every review, whether the
-- mission still fits the situation he can see; if he says it does not ("stale"), the issuer hears it ONCE per
-- mandate, in his words, as a message - not a nag every five minutes. The age and the threshold are code; whether
-- the mission still fits is his judgement.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][MANDATE] " .. tostring(msg)) end
end

local STALE_MIN = 120   -- game minutes before a mission is old enough to question
AI_Influence.STALE_MIN = STALE_MIN
AI_Influence._staleRaised = AI_Influence._staleRaised or {}
-- SETTINGS (aic_tune.lua): officers question missions - 0 OFF, 1 OBJECT ONLY (#548), 2 OBJECT AND REVIEW (#547 too, as built)
AI_Influence.MANDATE_Q = 2
-- SETTINGS: doctrine on trial (#549) - OFF = a lesson is still tallied but never put in question
AI_Influence.DOCTRINE_TRIAL = true

-- the prompt block for a mission of this age (minutes); "" while it is young
function AI_Influence.StaleBlock(mage)
    local m = tonumber(mage)
    if (tonumber(AI_Influence.MANDATE_Q) or 2) < 2 then return "" end
    if not m or m < (tonumber(AI_Influence.STALE_MIN) or STALE_MIN) then return "" end
    local h = math.floor(m / 60 + 0.5)
    return "\n\nYOUR MISSION IS " .. h .. " HOUR" .. (h == 1 and "" or "S") .. " OLD (engine time since it was given). Situations"
        .. " move. Judged from what you can see above, does it STILL fit? If it no longer does, say why in \"stale\""
        .. " (one sentence) - your superior will hear it. If it still fits, leave \"stale\" empty."
end

-- the officer's verdict: a real reason, or nil (empty / placeholder / "no" means it still fits)
function AI_Influence.StaleReason(v)
    local s = tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local low = s:lower()
    if s == "" or #s < 8 or low:find("<", 1, true) or low == "none" or low == "no" or low == "false" or low == "null"
        or low:find("^still fits") or low:find("^it still fits") then return nil end
    return s:sub(1, 240)
end

-- #548 SPEC-412 enhancement 4 - UNPROMPTED ARGUMENT-BACK. On the review that STARTS a mission (fresh=1) he may object:
-- he still carries it out, but the issuer hears the objection once, in his words, without having asked.
function AI_Influence.ObjectBlock(fresh)
    if tostring(fresh or "") ~= "1" or (tonumber(AI_Influence.MANDATE_Q) or 2) < 1 then return "" end
    return "\n\nYOU HAVE JUST RECEIVED THIS MISSION. You will carry it out - but if, from what you can see, it is wrong (it"
        .. " risks your ships for little, contradicts the situation, or wastes them), say so plainly in \"object\" (one"
        .. " sentence) - your superior will hear it. Leave it empty if you have no objection."
end

-- once per mandate (cmdid + its issue time): message the player with his reason
-- kind "stale" (#547) or "object" (#548)
function AI_Influence.StaleRaise(cmdid, mt, who, reason, kind, carrying)
    local key = tostring(kind or "stale") .. ":" .. tostring(cmdid) .. "@" .. tostring(mt or "")
    if AI_Influence._staleRaised[key] then return false end
    AI_Influence._staleRaised[key] = true
    -- CLAUDE 579: carrying == false - he objects AND gave no order (live 577: the record said "is carrying it out" of such a mission)
    local objText = (carrying == false) and " objects to the mission he was just given (and has given no order for it): "
        or " objects to the mission he was just given (and is carrying it out): "
    -- CLAUDE VOICE-ALL V8 (AGENT-WAYS): the officer says it in their own words; the plain line otherwise
    local mtitle = ((kind == "object") and "OBJECTION - " or (kind == "doctrine") and "DOCTRINE IN QUESTION - " or "MISSION REVIEW - ") .. tostring(who or cmdid)
    local mbody = tostring(who or "Your officer") .. ((kind == "object") and objText
        or (kind == "doctrine") and ": " or " questions his standing mission: ") .. tostring(reason) .. " [Speak to him to revise it, or let it stand.]"
    local voiced = who and AI_Influence.VoiceFrom and AI_Influence.VoiceFrom({ name = tostring(who), role = "an officer of the commander's fleet", officer = true }, mtitle, mbody, "normal", tostring(cmdid or ""),
        (kind == "object") and ((carrying == false) and "You object to the mission the commander just gave you, and you have given no order for it."
            or "You object to the mission the commander just gave you, though you are carrying it out.") or ((kind == "doctrine") and "You have doubts about a doctrine you were given."
            or "You question whether your standing mission still makes sense."), tostring(who or ""), "personnel")
    if not voiced and AddUITriggeredEvent then
        pcall(function()
            AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = ((kind == "object") and "OBJECTION - " or (kind == "doctrine") and "DOCTRINE IN QUESTION - " or "MISSION REVIEW - ") .. tostring(who or cmdid),
                body = tostring(who or "Your officer") .. ((kind == "object") and objText
                    or (kind == "doctrine") and ": " or " questions his standing mission: ") .. tostring(reason)
                    .. " [Speak to him to revise it, or let it stand.]",
                sender = tostring(who or ""), priority = "normal", cmdid = tostring(cmdid or ""),
            })
        end)
    end
    log("AIC " .. ((kind == "object") and "OBJECTION " or (kind == "doctrine") and "DOCTRINE IN QUESTION " or "STALE MANDATE ") .. tostring(cmdid) .. " (" .. tostring(who) .. "): " .. tostring(reason))
    return true
end

-- CLAUDE (Codex paused) 575 AN ORDER HANDED DOWN NEVER DIES IN SILENCE (live #1110b574: Callum Peterson, handed "post a picket on
-- Hatikvah's Choice I", planned "Unable to post picket - no ships under my command" to the log only; he captains the Helios and
-- has an officer seated under him; the Commander had heard "Mission passed ... Their plan is awaited" and nothing more).
-- pure: the head line of YOUR FORCE RIGHT NOW for an officer with no roster - a verdict from the engine's facts, never a bare
-- "(no ships listed)" when he has his own ship or officers seated under him
function AI_Influence.NoRosterVerdict(hasSelf, under)
    under = tonumber(under) or 0
    if not hasSelf and under <= 0 then return "(no ships listed)" end
    local with, how = {}, {}
    if hasSelf then
        with[#with + 1] = "YOUR OWN SHIP (below)"
        how[#how + 1] = "fly it yourself - an order with no \"who\" is an order to your own ship"
    end
    if under > 0 then
        with[#with + 1] = "the " .. under .. " OFFICER" .. ((under == 1) and "" or "S") .. " SEATED UNDER YOU (below)"
        how[#how + 1] = "give it to an officer seated under you by his ship ID"
    end
    return "(no other ships in your own formation) VERDICT: you are NOT without means. For a mission you command "
        .. table.concat(with, " and ") .. ": " .. table.concat(how, ", or ")
        .. ". \"I have no ships\" is not true of you, and it is not a plan."
end
-- pure: what the Commander is told when a mission just handed down gets no order -> title, body, brief
function AI_Influence.MissionUnstartedText(who, from, said, objection)
    who, from = tostring(who or "Your officer"), tostring(from or "")
    local by = (from ~= "" and from ~= "player" and from ~= who) and (" by " .. from) or ""
    -- 579: his objection, when he made one, IS the reason (one message for one event)
    local why = AI_Influence.StaleReason(objection) or AI_Influence.StaleReason(said) or "no reason was given"
    return "MISSION NOT STARTED - " .. who,
        who .. " was handed a mission" .. by .. " and has given no order for it. In their words: " .. why
            .. " [Speak to them, or give the mission to another.]",
        "You were handed a mission and you have given no order for it. You are telling the commander so, plainly, and you give the"
            .. " reason exactly as the facts state it - no other reason."
end
-- 576 SETTINGS (aic_tune.lua m_stall): a mission nobody starts - 2 THEY TELL YOU (the officer's message and the chain's record),
-- 1 THE CHAIN KNOWS (no message; the officers above know and say so when asked), 0 SILENT (as before 575)
AI_Influence.MANDATE_STALL = 2
-- pure (576): what the officers above him carry on their record (live 574: asked "is the picket posted?", Commodore Keppel knew
-- only "I passed an operation order to Bolo Bo" and invented the rest)
function AI_Influence.MissionStalledFact(who, from, plan, said)
    who, from = tostring(who or "An officer"), tostring(from or "")
    local by = (from ~= "" and from ~= "player" and from ~= who) and (" by " .. from) or ""
    local why = AI_Influence.StaleReason(said) or "no reason was given"
    local what = tostring(plan or ""):gsub("%s+", " "):gsub('"', "'"):sub(1, 90)
    if not why:find("[%.!%?]$") then why = why .. "." end
    -- 579: who HOLDS it comes first (live 578: with the old wording on his line the officer still said "unassigned")
    return "[mission not started] The mission \"" .. what .. "\" is with " .. who .. ((by ~= "") and (" (handed down" .. by .. ")") or "")
        .. ", and " .. who .. " has given NO order for it - no ship has been sent on it."
        .. " In their words: " .. why .. " Unless a later record says an order was given, nothing is being done about it."
end
-- live (576/577): the officers above him in the corps chain get a fact on their record (at most three) -> how many.
-- 577: through the lane mission facts already use (aic_reports.lua MandateEvent: MemLand reaches an OPEN conversation's copy of
-- the record too - the superior you are talking to must know it as well)
-- pure (579): is this record of a mission held by this officer? (either wording: 579 'is with <who>', 576-578 '<who> was handed')
function AI_Influence.MissionTrailAbout(text, who)
    local t = tostring(text or "")
    who = tostring(who or "")
    if who == "" or not (t:find("^%[mission not started%] ") or t:find("^%[mission started%] ")) then return false end
    return t:find('" is with ' .. who .. " (", 1, true) ~= nil or t:find('" is with ' .. who .. ",", 1, true) ~= nil
        or t:find("] " .. who .. " was handed this mission", 1, true) ~= nil
end
-- pure (579): a record takes the place of the older records about the same officer -> how many were replaced
function AI_Influence.MissionTrailReplace(card, who)
    local n = 0
    if type(card) ~= "table" or type(card.facts) ~= "table" then return 0 end
    for i = #card.facts, 1, -1 do
        if type(card.facts[i]) == "table" and AI_Influence.MissionTrailAbout(card.facts[i].t, who) then table.remove(card.facts, i); n = n + 1 end
    end
    -- a report fact is also kept among the important memories (card.imp, AddCardFact -> promoteImportant): its copy goes too
    if type(card.imp) == "table" then
        for i = #card.imp, 1, -1 do
            if type(card.imp[i]) == "table" and AI_Influence.MissionTrailAbout(card.imp[i].t, who) then table.remove(card.imp, i) end
        end
    end
    return n
end
-- pure-ish (579): who handed it down - the event's own word, else the officer seated above him in the corps chain
function AI_Influence.MissionGiver(f)
    local A = AI_Influence
    local from = tostring(type(f) == "table" and f.from or "")
    if from ~= "" then return from end
    local seed = tostring(type(f) == "table" and f.cmdrseed or "")
    if seed == "" or not A.CorpsChainOf or type(A._corps) ~= "table" then return "" end
    local c = A.CorpsChainOf(A._corps, "npc" .. seed:gsub("%-", "m"))
    return (c and type(c.superior) == "table" and tostring(c.superior.n or "")) or ""
end
function AI_Influence.MissionTrailChain(f, fact, weight, who)
    local A = AI_Influence
    local seed = tostring(f.cmdrseed or "")
    local lane = A.MemLand or A.WithCard
    if seed == "" or not (A.CorpsChainOf and lane and A.AddCardFact) or type(A._corps) ~= "table" then return 0 end
    local c = A.CorpsChainOf(A._corps, "npc" .. seed:gsub("%-", "m"))
    if not c or type(c.chain) ~= "table" then return 0 end
    local n = 0
    for i = 1, math.min(3, #c.chain) do
        local occ = c.chain[i].occ
        if type(occ) == "table" and tostring(occ.t or "") ~= "" then
            pcall(lane, occ.t, function(card)
                A.MissionTrailReplace(card, who)   -- 579: one current record per officer who holds a mission
                A.AddCardFact(card, fact, "game_observed", tonumber(weight) or 12, "report")
            end)
            n = n + 1
        end
    end
    return n
end
function AI_Influence.MissionUnstartedChain(f, obj)
    local who = (f.cmdr and f.cmdr ~= "") and f.cmdr or f.ship
    return AI_Influence.MissionTrailChain(f, AI_Influence.MissionStalledFact(who, AI_Influence.MissionGiver(f), f.plan,
        AI_Influence.StaleReason(obj.object) or obj.say), 12, who)
end
-- pure (577): the record the officers above carry when a mission handed down IS started - orders given, never "done"
function AI_Influence.MissionStartedFact(who, from, plan, said, n)
    who, from, n = tostring(who or "An officer"), tostring(from or ""), tonumber(n) or 0
    local by = (from ~= "" and from ~= "player" and from ~= who) and (" by " .. from) or ""
    local why = AI_Influence.StaleReason(said)
    local what = tostring(plan or ""):gsub("%s+", " "):gsub('"', "'"):sub(1, 90)
    if why and not why:find("[%.!%?]$") then why = why .. "." end
    return "[mission started] The mission \"" .. what .. "\" is with " .. who .. ((by ~= "") and (" (handed down" .. by .. ")") or "")
        .. ", and " .. who .. " gave " .. n .. " order" .. ((n == 1) and "" or "s") .. " for it."
        .. (why and (" In their words: " .. why) or "") .. " An order given is not yet a task done."
end
-- live (577): once per mission, when the first plan of a mission just handed down gives orders
function AI_Influence.MissionStarted(cmdid, f, obj, n)
    f, obj = type(f) == "table" and f or {}, type(obj) == "table" and obj or {}
    if (tonumber(AI_Influence.MANDATE_STALL) or 2) <= 0 then return false end
    local key = "started:" .. tostring(cmdid) .. "@" .. tostring(f.plan or ""):sub(1, 60)
    if AI_Influence._staleRaised[key] then return false end
    AI_Influence._staleRaised[key] = true
    local who = (f.cmdr and f.cmdr ~= "") and f.cmdr or f.ship
    local from = AI_Influence.MissionGiver(f)
    local told = AI_Influence.MissionTrailChain(f, AI_Influence.MissionStartedFact(who, from, f.plan, obj.say, n), 12, who)
    log("AIC MISSION STARTED " .. tostring(cmdid) .. " (" .. tostring(who) .. ", handed down by " .. ((from ~= "") and from or "?") .. "): "
        .. tostring(n) .. " order(s); " .. told .. " officer(s) above know")
    return true
end
-- live: once per mission (the officer + the mission's first words), voiced by the officer, the plain line otherwise
function AI_Influence.MissionUnstarted(cmdid, f, obj)
    f, obj = type(f) == "table" and f or {}, type(obj) == "table" and obj or {}
    local mode = tonumber(AI_Influence.MANDATE_STALL) or 2
    if mode <= 0 then return false end
    local key = "unstarted:" .. tostring(cmdid) .. "@" .. tostring(f.plan or ""):sub(1, 60)
    if AI_Influence._staleRaised[key] then return false end
    AI_Influence._staleRaised[key] = true
    local who = (f.cmdr and f.cmdr ~= "") and f.cmdr or f.ship
    local told = AI_Influence.MissionUnstartedChain(f, obj)
    if mode >= 2 then
        local title, body, brief = AI_Influence.MissionUnstartedText(who, AI_Influence.MissionGiver(f), obj.say, obj.object)
        local voiced = who and AI_Influence.VoiceFrom and AI_Influence.VoiceFrom({ name = tostring(who), role = "an officer of the commander's fleet", officer = true },
            title, body, "high", tostring(cmdid or ""), brief, tostring(who or ""), "personnel")
        if not voiced and AddUITriggeredEvent then
            pcall(function()
                AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, body = body, sender = tostring(who or ""), priority = "high", cmdid = tostring(cmdid or "") })
            end)
        end
    end
    log("AIC MISSION NOT STARTED " .. tostring(cmdid) .. " (" .. tostring(who) .. ", handed down by "
        .. ((AI_Influence.MissionGiver(f) ~= "") and AI_Influence.MissionGiver(f) or "?") .. "): "
        .. tostring(obj.say or ""):sub(1, 160) .. " | the Commander " .. ((mode >= 2) and "is told" or "is not messaged") .. "; " .. told .. " officer(s) above know")
    return true
end

-- CLAUDE (Codex paused) 578 (live 577): what the Commander asks about rides on his own line (the #569d method).
-- pure: the newest records of missions handed down (576-577) whose mission shares a word of five letters or more with the
-- Commander's line -> lines for his message, newest first, at most max
function AI_Influence.TrailFactsFor(facts, text, max)
    local words = {}
    for w in tostring(text or ""):lower():gmatch("[%a']+") do if #w >= 5 then words[w] = true end end
    local hits, out = {}, {}
    max = tonumber(max) or 2
    for i, f in ipairs(type(facts) == "table" and facts or {}) do
        local t = tostring(type(f) == "table" and f.t or "")
        if t:find("^%[mission not started%] ") or t:find("^%[mission started%] ") then
            local mission = (t:match('^%[mission [%a ]+%] The mission "(.-)" is with ') or t:match(': "(.-)" %- and ') or ""):lower()
            local share = false
            for w in mission:gmatch("[%a']+") do if #w >= 5 and words[w] then share = true; break end end
            if share then hits[#hits + 1] = { t = t, d = tonumber(f.d) or 0, i = i } end
        end
    end
    -- newest first by the record's own hour; a full record is re-sorted by weight (AddCardFact), so position alone is not age
    table.sort(hits, function(a, b) if a.d ~= b.d then return a.d > b.d end return a.i > b.i end)
    for k = 1, math.min(max, #hits) do
        out[#out + 1] = "ON RECORD ABOUT A MISSION YOU HANDED DOWN: " .. hits[k].t:gsub("^%[mission [%a ]+%] ", ""):sub(1, 400)
            .. " - answer from this record; any earlier line of yours that says otherwise is out of date"
    end
    return out
end
-- pure: the sectors on his charts that the Commander's line names (whole names, the longest first, at most three) -> list of exact names
function AI_Influence.ChartedMentions(known, text)
    local low = tostring(text or ""):lower():gsub("\226\128\153", "'")
    local names = {}
    for _, n in ipairs(type(known) == "table" and known or {}) do
        if type(n) == "string" and #n >= 4 then names[#names + 1] = n end
    end
    table.sort(names, function(a, b) if #a ~= #b then return #a > #b end return a < b end)
    local hit = {}
    for _, n in ipairs(names) do
        local a, b = low:find(n:lower():gsub("\226\128\153", "'"), 1, true)
        if a and #hit < 3 then
            local before, after = (a > 1) and low:sub(a - 1, a - 1) or " ", low:sub(b + 1, b + 1)
            if not before:match("[%w]") and not after:match("[%w]") then
                hit[#hit + 1] = n
                low = low:sub(1, a - 1) .. string.rep(" ", b - a + 1) .. low:sub(b + 1)
            end
        end
    end
    return hit
end

function AI_Influence.SectorFactsFor(known, text)
    local hit = AI_Influence.ChartedMentions(known, text)
    if #hit == 0 then return nil end
    return "ON YOUR CHARTS (the engine's own list): " .. table.concat(hit, "; ") .. " - "
        .. ((#hit == 1) and "a SECTOR you know, not a station" or "SECTORS you know, not stations")
        .. "; a ship can be ordered there by that exact name. Any earlier line of yours that says otherwise was wrong"
end

-- #549 SPEC-356 slice 2 / SPEC-412 enhancement 3 - OUTCOME CORRELATION. Every lesson an officer holds is tallied
-- against what happened under his command while he held it: missions completed (w) and ships lost (l). Coarse on
-- purpose - it is everything under him while the lesson stood, and the prompt says so. When a lesson has cost at
-- least 2 ships and more than it has won, it is IN QUESTION: he is told (and remembers) and the player hears it once.
function AI_Influence.DoctrineTally(card, kind)
    local q = {}
    if type(card) ~= "table" or type(card.doctrine) ~= "table" then return q end
    for _, d in ipairs(card.doctrine) do
        if kind == "win" then d.w = (tonumber(d.w) or 0) + 1
        elseif kind == "loss" then d.l = (tonumber(d.l) or 0) + 1 end
        if AI_Influence.DOCTRINE_TRIAL ~= false and not d.q and (tonumber(d.l) or 0) >= 2 and (tonumber(d.l) or 0) > (tonumber(d.w) or 0) then
            d.q = true
            q[#q + 1] = d
        end
    end
    return q
end

function AI_Influence.DoctrineOutcome(params)
    local p = {}
    for pair in string.gmatch(tostring(params or ""), "([^|]+)") do
        local eq = string.find(pair, "=")
        if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
    end
    local seed = tostring(p.seed or "")
    -- #600 SPEC-598 S3: every loss and kill feeds the officer's after-action ledger (whether or not he holds lessons),
    -- and a loss counts against the player's own doctrine while it stands
    if AI_Influence.AarNote then pcall(AI_Influence.AarNote, p) end
    if p.kind == "loss" and AI_Influence.DocTallyPlayer then pcall(AI_Influence.DocTallyPlayer, "loss") end
    if p.kind ~= "loss" and p.kind ~= "win" then return end   -- a kill is a fact for the review, not a lesson's win
    if seed == "" or seed == "nil" or not AI_Influence.LoadCard then return end
    local tok = "npc" .. seed:gsub("%-", "m")
    AI_Influence.LoadCard(tok, function(card)
        if type(card) ~= "table" or type(card.doctrine) ~= "table" or #card.doctrine == 0 then return end   -- nothing taught
        local q = AI_Influence.DoctrineTally(card, tostring(p.kind))
        log("AIC DOCTRINE " .. tostring(p.kind) .. " under " .. tostring(p.who) .. " (" .. #card.doctrine .. " lesson(s) tallied)"
            .. ((p.kind == "loss") and (": lost " .. tostring(p.ship) .. " to " .. tostring(p.by)) or ""))
        for _, d in ipairs(q) do
            local line = "My doctrine \"" .. tostring(d.t) .. "\" has cost us " .. tostring(d.l) .. " ships against "
                .. tostring(d.w or 0) .. " missions completed since I adopted it."
            if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, line, "game_observed", 9, "report") end
            AI_Influence.StaleRaise(tostring(p.who), tostring(d.t):sub(1, 60), tostring(p.who), line .. " I want to discuss dropping it.", "doctrine")
        end
        AI_Influence.StoreCard(tok, card)
    end)
end

-- the record a lesson carries into his prompt
function AI_Influence.DoctrineRecordText(d)
    if type(d) ~= "table" then return "" end
    local w, l = tonumber(d.w) or 0, tonumber(d.l) or 0
    if w == 0 and l == 0 then return "" end
    return " - since you adopted it, under your command: " .. w .. " mission" .. (w == 1 and "" or "s") .. " completed, "
        .. l .. " ship" .. (l == 1 and "" or "s") .. " lost" .. (d.q and " - IT HAS COST YOU MORE THAN IT HAS WON; say so, and drop it if you agree" or "")
end

if RegisterEvent then
    RegisterEvent("AIChat.doctrine_outcome", function(_, params) pcall(AI_Influence.DoctrineOutcome, params) end)
end

-- ============================================================================================================================
-- AUTH-AC (SPEC-AUTH-01; Ken 2026-10-29 accepted): a commander commands the officers the CORPS CHAIN seats under him, not
-- only his vanilla fleet - authority is a mod-owned registry, the vanilla tree is a formation mechanic. Live, before: 2 of 2
-- delegations down the corps chain were refused ("DELEGATION REFUSED - [Helios PKR-814] is not under this commander"), so no
-- plan review ran in 6 game hours. Where the order loop (aic_uix.lua) would refuse a name his vanilla fleet does not answer
-- to, it asks here: the officers who REPORT to his seat (CorpsReportsTo, the nearest-occupied rule), by his ship's idcode, his
-- ship's name or his own name - one officer, never a guess between two.
--   AUTH-AC-2 HIS MISSION (default): an officer who commands ships is handed the step as a mandate (delegate) he plans himself
--   (his plan review, md/aic_opord_execution.xml #497); an officer with no ships of his own is ordered directly - his ship is
--   his command. YOUR ORDERS: the step always goes straight to that officer's ship, the commander steering him.
-- The approved idcodes ride with the order set (chn, chi<n>) and MD adds exactly those ships of the player's to the speaker's
-- roster. Never an officer outside his chain: the #317 refusal stands for everything else.
-- SETTINGS MILITARY > ORDERS "Officers command by" THE CORPS CHAIN / VANILLA FLEET (the old refusal exactly) and "A delegation
-- to a seated officer is" HIS MISSION / YOUR ORDERS. Gate: tools/authchaingate_test.py.
AI_Influence.AUTH = AI_Influence.AUTH or {}
if AI_Influence.AUTH.byChain == nil then AI_Influence.AUTH.byChain = 1 end   -- 1 = the corps chain, 0 = the vanilla fleet only
if AI_Influence.AUTH.mission == nil then AI_Influence.AUTH.mission = 1 end   -- 1 = his mission (a mandate), 0 = your orders

-- CODEX investigation admission: a ship's mission planner is not the CI case owner.
-- Recognise this explicit unsupported task class, not every mention of a spy or an
-- operational objective written in natural language. Never silently turn it into patrol.
function AI_Influence.DelegationBlocked(text)
    if type(text) ~= "string" then return nil end
    local s = text:sub(1, 900):lower():gsub("[_%-]", " "):gsub("%s+", " "):gsub("^%s+", "")
    for _ = 1, 5 do
        local before = s
        s = s:gsub("^please%s+", ""):gsub("^quietly%s+", ""):gsub("^discreetly%s+", "")
            :gsub("^i need you to%s+", ""):gsub("^you are to%s+", ""):gsub("^your mission is to%s+", "")
        if s == before then break end
    end
    local domain = s:find("espion", 1, true) or s:find("counter intelligence", 1, true)
        or s:find("%f[%a]spy%f[%A]") or s:find("%f[%a]spies%f[%A]")
        or s:find("%f[%a]traitors?%f[%A]") or s:find("%f[%a]moles?%f[%A]")
        or s:find("%f[%a]treason%f[%A]") or s:find("%f[%a]betray%a*")
    if not domain then return nil end
    local first = s:match("^(%a+)")
    local inquiry = ({ investigate = true, uncover = true, expose = true, identify = true,
        find = true, catch = true, hunt = true, track = true, discover = true, screen = true })[first]
    if not inquiry and ({ conduct = true, open = true, run = true, lead = true, launch = true })[first] then
        inquiry = s:find("investigation", 1, true) or s:find("inquiry", 1, true)
    end
    if not inquiry then return nil end
    return "No investigation was opened. A ship task cannot open a spy case; pursue a reported approach through the Directorate."
end
function AI_Influence.DelegationBrief()
    return " Delegation passes a mission for planning, not proof it is under way or complete. A ship task cannot open a spy investigation"
        .. " or supply its findings: pursue a reported approach through the Directorate. Offer patrol or reconnaissance as a separate alternative."
        .. " When you delegate, the recipient learns the mission; do not claim it stayed between only you and the commander unless you deliberately"
        .. " deceive under the existing motive and declared-bluff rules."
end
-- END CODEX investigation admission

-- CODEX AUTH-AC: keep native formation counts separate from corps reports; the sets may overlap.
-- The census contains the player's real ship captains. A missing/removed officer grants no command.
local function chainRoster()
    local byTok = {}
    for _, o in ipairs(AI_Influence._corpsOfficersAll or {}) do
        if o.token and tostring(o.id or "") ~= "" then byTok[tostring(o.token)] = o end
    end
    return byTok
end
local function chainPresent(st, r, byTok)
    local occ = r and r.occ
    return occ and st.by and st.by[tostring(occ.t)] == r.billet
        and not (AI_Influence.CorpsAbsent and AI_Influence.CorpsAbsent(occ)) and byTok[tostring(occ.t)]
end
-- Only nearest present reports, never peers or officers below an occupied report.
function AI_Influence.AuthChainUnder(ctx, includeReports)
    local A = AI_Influence
    if tonumber(A.AUTH.byChain) ~= 1 or (ctx and tostring(ctx.npc_owned or "") == "0") then return {} end
    if type(ctx) ~= "table" or tostring(ctx.seed or ctx.npc_seed or "") == "" then return {} end
    local st = A._corps
    local tok = A.ResolveNpcToken and (A.ResolveNpcToken(ctx or {})) or nil
    local bid = st and st.by and tok and st.by[tostring(tok)]
    local occ = bid and st.seat and st.seat[bid]
    local byTok = chainRoster()
    if not (occ and tostring(occ.t) == tostring(tok) and byTok[tostring(tok)] and A.CorpsReportsTo)
        or (A.CorpsAbsent and A.CorpsAbsent(occ)) then return {} end
    local out, seen = {}, {}
    for _, r in ipairs(A.CorpsReportsTo(st, bid) or {}) do
        local o = chainPresent(st, r, byTok)
        if o and not seen[tostring(o.id)] then
            local reports, reportIds = 0, {}
            local reportRows = includeReports and {} or nil
            for _, child in ipairs(A.CorpsReportsTo(st, r.billet) or {}) do
                local c = chainPresent(st, child, byTok)
                if c and c.id ~= o.id and not reportIds[c.id] then
                    reports, reportIds[c.id] = reports + 1, true
                    if reportRows then reportRows[#reportRows + 1] = c end
                end
            end
            seen[tostring(o.id)] = true
            out[#out + 1] = { id = tostring(o.id), ship = tostring(o.ship or ""), name = tostring(o.name or r.occ.n or ""),
                tok = tostring(o.token), subs = tonumber(o.subs) or 0, reports = reports, reportRows = reportRows,
                fighter = tostring(o.cls or "") == "S", census = o, vcmd = tostring(o.vcmd or "") }
        end
    end
    return out
end

-- A seated report may also command hulls attached to its ship in X4, with no separate Corps seat.
local function addReportedWings(out, seen, heads, state, census)
    if #out >= 60 or not (GetSubordinates and GetComponentData and ConvertIDTo64Bit and AI_Influence.OwnShipList) then return end
    local own, seated = {}, {}
    for _, ship in ipairs(AI_Influence.OwnShipList()) do own[ship.id] = ship.component end
    for token, officer in pairs(census) do
        local billet = state.by[token]
        local occ = billet and state.seat[billet]
        if occ and chainPresent(state, { billet = billet, occ = occ }, census) == officer then
            seated[tostring(officer.id)] = true
        end
    end

    local wings, order = {}, {}
    for _, head in ipairs(heads) do
        local leader = own[head.id]
        local ok, subs = pcall(function()
            if not leader then return end
            local owner, code = GetComponentData(leader, "owner", "idcode")
            if owner == "player" and code == head.id then return GetSubordinates(leader) end
        end)
        for _, handle in ipairs(ok and type(subs) == "table" and subs or {}) do
            local read, child, owner, id, name = pcall(function()
                local component = ConvertIDTo64Bit(handle)
                return component, GetComponentData(component, "owner", "idcode", "name")
            end)
            if read and child and own[id] == child and owner == "player" and not seen[id] and not seated[id] then
                if wings[id] == nil then
                    wings[id] = { id = id, ship = tostring(name or ""), name = "", via = head.via, parent = head.id }
                    order[#order + 1] = id
                elseif wings[id] and wings[id].parent ~= head.id then
                    wings[id] = false -- two native readbacks disagree about the parent
                end
            end
        end
    end
    for _, id in ipairs(order) do
        if #out >= 60 then break end
        if wings[id] then out[#out + 1] = wings[id] end
    end
end

-- CLAUDE (Codex paused) 553 ORDERS GO DOWN THE CHAIN: the present officers seated BELOW each of his nearest reports, any depth.
-- He does not order them (the chain rule above stands); an order for one of them is handed to the report who holds it.
-- -> { { id, ship, name, via = <the nearest report's entry from AuthChainUnder> } }, at most 60
function AI_Influence.AuthChainBelow(ctx)
    local A = AI_Influence
    local under = A.AuthChainUnder(ctx)
    if #under == 0 then return {} end
    local st, byTok = A._corps, chainRoster()
    local out, seen, heads = {}, {}, {}
    for _, u in ipairs(under) do
        seen[u.id] = true
        heads[#heads + 1] = { id = u.id, via = u }
    end
    for _, u in ipairs(under) do
        local top = st.by and st.by[tostring(u.tok)]
        local queue, depth = { top }, 0
        while #queue > 0 and depth < 6 and #out < 60 do
            local nextQ = {}
            for _, bid in ipairs(queue) do
                for _, r in ipairs((bid and A.CorpsReportsTo(st, bid)) or {}) do
                    local o = chainPresent(st, r, byTok)
                    if o and not seen[tostring(o.id)] and #out < 60 then
                        seen[tostring(o.id)] = true
                        out[#out + 1] = { id = tostring(o.id), ship = tostring(o.ship or ""), name = tostring(o.name or ""), via = u }
                        heads[#heads + 1] = out[#out]
                    end
                    if r.billet then nextQ[#nextQ + 1] = r.billet end
                end
            end
            queue, depth = nextQ, depth + 1
        end
    end
    addReportedWings(out, seen, heads, st, byTok)
    return out
end

-- pure: the one officer a spoken name means, or nil (none, or two of them)
local function words(s) return " " .. tostring(s or ""):lower():gsub("[^%w%-']", " "):gsub("%s+", " ") .. " " end
function AI_Influence.AuthChainMatch(spoken, under, fullNameOnly)
    local q = words(spoken)
    local id = tostring(spoken or ""):upper():match("%u%u%u%-%d%d%d")
    local hit
    for _, o in ipairs(under or {}) do
        local yes = (id and id == o.id)
        if not yes and not id then
            if o.ship ~= "" and q:find(words(o.ship), 1, true) then yes = true end
            if not yes and o.name ~= "" then
                if q:find(words(o.name), 1, true) then yes = true end
                if not fullNameOnly then
                    for w in o.name:lower():gmatch("[%w']+") do
                        if #w > 2 and q:find(" " .. w .. " ", 1, true) then yes = true end
                    end
                end
            end
        end
        if yes then
            if hit and hit.id ~= o.id then return nil end
            hit = o
        end
    end
    return hit
end

-- pure: his step as a mission in words ("patrol the north gate in Argon Prime")
function AI_Influence.AuthMissionText(st)
    local t = tostring(st.verb or "")
    if st.target and tostring(st.target) ~= "" then t = t .. " " .. tostring(st.target) end
    if st.sector and tostring(st.sector) ~= "" then t = t .. " in " .. tostring(st.sector) end
    -- A typed Patrol lifetime must survive becoming a subordinate's mission.
    -- These are the existing payload/MD bounds, not a new timing policy.
    if t:match("^[Pp][Aa][Tt][Rr][Oo][Ll]%f[%A]") and (tonumber(st["until"]) or 0) > 0 then
        t = t .. " for " .. math.floor(math.max(5, math.min(120, tonumber(st["until"])))) .. " minutes"
    end
    if st.text and tostring(st.text) ~= "" then t = t .. ": " .. tostring(st.text) end
    return t
end

local function chainTitleAndPosting(census, tok)
    local A = AI_Influence
    local st = A._corps
    local occ = st and st.by and st.by[tok] and st.seat[st.by[tok]]
    local rank = occ and occ.r
    if A.CorpsRankOf and type(A._rankRegistry) == "table" then rank = A.CorpsRankOf(census, A._rankRegistry) end
    local title = (rank and A.SaRankTitle) and A.SaRankTitle(rank) or "Officer"
    local posting = A.ReportUnitOf and A.ReportUnitOf(tok) or nil
    if occ and occ.a then
        local effective, billet
        if A.RankPostKey then effective, billet = A.RankPostKey(tok, rank, st) end
        if billet and A.SaRankTitle then
            posting = "acting in the " .. A.SaRankTitle(effective) .. " billet for " .. billet.scope
            -- CLAUDE 580 RANK-STYLE-1: the one title rule (aic_rank.lua)
            if A.RankStyle then title, posting = A.RankStyle(title, A.SaRankTitle(effective), billet.scope, posting) end
        elseif posting then
            posting = "acting posting in " .. posting
        end
    end
    return title, posting
end

local function chainReportQuestion(said)
    local q = words(said)
    if q:match("^ what ") then
        return q:match(" ranks? ") or q:match(" posts? ") or q:match(" billets? ")
    end
    return (q:match("^ who ") or q:match("^ which ") or q:match("^ how many ")
        or q:match("^ name ") or q:match("^ list "))
        and (q:match(" reports? ") or q:match(" under ") or q:match(" subordinates? ") or q:match(" answers? to "))
end

local function chainReportSubjectText(said, session)
    local q = words(said)
    local reference = q:match("^ name (.-) +$") or q:match("^ list (.-) +$") or q:match("^ who are (.-) +$")
    if reference and (reference == "them" or reference == "that officer"
        or reference:match("^those officers?$") or reference:match("^those [%w%-]+ officers$")) then
        if not session or session.turns < 1 then return nil end
        if chainReportQuestion(session.lastLine) then return session.lastLine end
        -- Skip one interruption only. A more recent question about who is in a group
        -- can have its own referent, so do not reuse the older Corps subject.
        local last = words(session.lastLine)
        if last:match(" who ") or last:match(" which ") or last:match(" how many ")
            or last:match(" names? ") or last:match(" list ") then return nil end
        if session.turns >= 2 and chainReportQuestion(session.previousLine) then return session.previousLine end
        return nil
    end
    if chainReportQuestion(said) then return said end
end

local function chainReportNames(subject)
    local names = {}
    for _, row in ipairs(subject.reportRows) do
        if #names == 4 then break end
        if type(row.name) == "string" and row.name ~= "" then
            local title, posting = chainTitleAndPosting(row, tostring(row.token))
            names[#names + 1] = title .. " " .. row.name .. (posting and (" (" .. posting .. ")") or "")
        end
    end
    if #names == 0 then return nil end
    local remaining = subject.reports - #names
    return table.concat(names, ", ") .. (remaining > 0 and (" and " .. remaining .. " more") or "")
end

local function chainReportAnswer(subject, names)
    if not subject then return "" end
    if subject.reports == 0 then
        return " The current briefing cannot confirm the officers reporting to " .. subject.name
            .. ". Say that this reporting list is unavailable."
    end
    local answer = " CURRENT CORPS RECORD. " .. subject.name .. " has " .. subject.reports .. " confirmed officer"
        .. (subject.reports == 1 and "" or "s") .. " reporting to their Corps post."
    if not names then return answer .. " Their names are unavailable in this briefing." end
    return answer .. " When asked who, give this count and the confirmed names listed with their post above."
end

-- AUTH-AC b: include the current authority roster and, for a named report question, its one confirmed sub-branch.
-- Planning callers omit the question and retain the ordinary briefing.
-- 554 (live 553: the Admiral still refused and nothing said why his chain was empty): why the corps chain gives this speaker
-- no reports, in words for the log. "" = it does give him some.
function AI_Influence.AuthChainWhy(ctx)
    local A = AI_Influence
    if tonumber(A.AUTH.byChain) ~= 1 then return "the setting is VANILLA FLEET" end
    if type(ctx) ~= "table" then return "no context" end
    if tostring(ctx.npc_owned or "") == "0" then return "not the commander's own (npc_owned=0)" end
    if tostring(ctx.seed or ctx.npc_seed or "") == "" then return "no seed in the context" end
    local st = A._corps
    local tok = A.ResolveNpcToken and (A.ResolveNpcToken(ctx)) or nil
    if not tok then return "no token for this speaker" end
    local bid = st and st.by and st.by[tostring(tok)]
    if not bid then return "token " .. tostring(tok) .. " holds no corps seat" end
    local occ = st.seat and st.seat[bid]
    if not (occ and tostring(occ.t) == tostring(tok)) then return "seat " .. tostring(bid) .. " is not held by this token" end
    if not chainRoster()[tostring(tok)] then return "the speaker is not on the officer census (no ship id)" end
    if A.CorpsAbsent and A.CorpsAbsent(occ) then return "the speaker is marked absent" end
    local n = #(A.CorpsReportsTo and A.CorpsReportsTo(st, bid) or {})
    if n == 0 then return "seat " .. tostring(bid) .. " has no reports in the registry" end
    if #A.AuthChainUnder(ctx) == 0 then return "seat " .. tostring(bid) .. " has " .. n .. " report(s) but none is present on the census" end
    return ""
end
-- CLAUDE (Codex paused) 560, live 559: a delegate step with no "who" is for the speaker's own ship, and MD refuses it ("an officer
-- does not delegate to himself"). When its own words name exactly one officer seated under him - or he has exactly one - it is
-- that officer's. Rewrites st in place -> the officer's ship ID, or nil (nothing changed).
function AI_Influence.DelegateWho(st, ctx)
    if type(st) ~= "table" or tostring(st.verb or ""):lower() ~= "delegate" then return nil end
    if tostring(st.who or ""):gsub("%s", "") ~= "" then return nil end
    local under = AI_Influence.AuthChainUnder(ctx)
    if #under == 0 then return nil end
    local words = tostring(st.text or "") .. " " .. tostring(st.target or "")
    local hit, n = nil, 0
    for _, o in ipairs(under) do
        if tostring(o.id or "") ~= "" and words:find(tostring(o.id), 1, true) then n = n + 1 ; hit = hit or o end
    end
    if n == 0 and #under == 1 then hit = under[1] elseif n ~= 1 then return nil end
    st.who = tostring(hit.id)
    local pat = "^%s*[Dd]elegate%s+to%s+" .. tostring(hit.id):gsub("%-", "%%-") .. "%s*:%s*"
    st.text = (tostring(st.text or ""):gsub(pat, ""))
    return st.who
end

-- CLAUDE (Codex paused) 563, live 562: handed "Recall Erebus and Prometheus to Argon Prime", the Commodore's review wrote
-- {"verb":"recall","who":"all","target":"JSR-057","sector":"Argon Prime"} - the ship to be MOVED in "target", everybody in "who".
-- Spread over her roster it became 14 steps and the engine refused every one. A recall / goto_sector for nobody in particular
-- whose "target" is the ID of a ship the corps chain seats under him (directly or further down), and that names a sector, IS
-- an order for that ship: who = the ship, goto_sector, no target; its words say it is for that ship itself (they are kept if the
-- step becomes an officer's mission, ignored otherwise). Rewrites st in place -> the ship ID, or nil (nothing changed).
local CHAIN_MOVES = { recall = true, goto_sector = true }
function AI_Influence.ChainTargetShip(st, ctx)
    if type(st) ~= "table" or type(ctx) ~= "table" then return nil end
    if not CHAIN_MOVES[tostring(st.verb or ""):lower()] then return nil end
    local id = tostring(st.target or ""):upper():match("^%s*(%u%u%u%-%d%d%d)%s*$")
    if not id or tostring(st.sector or ""):gsub("%s", "") == "" then return nil end
    local who = tostring(st.who or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if not (who == "" or who:find("all", 1, true) or who:find("every", 1, true) or who == "ships" or who == "fleet") then return nil end
    local hit
    for _, o in ipairs(AI_Influence.AuthChainUnder(ctx)) do if tostring(o.id) == id then hit = hit or o end end
    if not hit then
        for _, o in ipairs(AI_Influence.AuthChainBelow(ctx)) do if tostring(o.id) == id then hit = hit or o end end
    end
    if not hit then return nil end
    st.who, st.verb, st.target = id, "goto_sector", nil
    st.text = "for " .. ((tostring(hit.ship or "") ~= "") and (tostring(hit.ship) .. " ") or "") .. id .. " itself"
    return id
end

-- CLAUDE (Codex paused) 559, live 558: a mandate is ONE mission per officer. Several delegate steps of one order to the same
-- officer become one mission ("move Erebus to Argon Prime; move Tempest to Argon Prime") - the second used to replace the first.
-- Pure; rewrites olist in place -> how many steps were joined into an earlier one.
function AI_Influence.MergeDelegates(olist)
    if type(olist) ~= "table" then return 0 end
    local first, out, merged = {}, {}, 0
    for _, st in ipairs(olist) do
        local isT = type(st) == "table"
        local who = isT and tostring(st.who or "") or ""
        if isT and tostring(st.verb or ""):lower() == "delegate" and who ~= "" then
            local f = first[who:upper()]
            local t = tostring(st.text or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if f then
                local have = tostring(f.text or "")
                if t ~= "" and not ("; " .. have .. "; "):find("; " .. t .. "; ", 1, true) then
                    f.text = (have ~= "") and (have .. "; " .. t) or t
                end
                merged = merged + 1
            else
                st.text = t
                first[who:upper()] = st
                out[#out + 1] = st
            end
        else
            out[#out + 1] = st
        end
    end
    if merged > 0 then
        for i = #olist, 1, -1 do olist[i] = nil end
        for i, st in ipairs(out) do olist[i] = st end
    end
    return merged
end

-- CLAUDE (Codex paused) 558 ONE ANSWER TO "IS THAT SHIP MINE?": the commander's ships named in his line that the speaker holds
-- through the corps chain. list = the commander's ships { id, name, sector }; under / below = AuthChainUnder / AuthChainBelow.
-- Pure. -> text ("" when none), ids (the ships it claimed, so the old "not under your command" line leaves them out)
-- 563: mode "plan" = the officer's own plan review (the ships his MISSION names); nil = a conversation, as before.
function AI_Influence.ChainNamedShips(said, list, under, below, mode)
    local A = AI_Influence
    local spoken = " " .. tostring(said or ""):gsub("[%p]", " ") .. " "
    local p = spoken:lower()
    -- 563 (Ken, live: "why is an Lt Cmdr getting an order from the admiral" - it was his acting Commodore): the officer who
    -- holds the ship by rank, name AND post when the record has him, so the link of the chain is heard
    local function officer(v)
        local title, posting
        if type(v.census) == "table" and v.tok then
            local ok, t, pp = pcall(chainTitleAndPosting, v.census, tostring(v.tok))
            if ok then title, posting = t, pp end
        end
        if title == "Officer" then title = nil end
        return ((title and title ~= "") and (title .. " ") or "") .. tostring(v.name) .. " " .. tostring(v.id)
            .. ((posting and posting ~= "") and (" (" .. posting .. ")") or "")
    end
    local nDirect = 0
    local hold = {}
    for _, o in ipairs(under or {}) do hold[tostring(o.id)] = { direct = true } end
    for _, o in ipairs(below or {}) do
        if not hold[tostring(o.id)] and type(o.via) == "table" then hold[tostring(o.id)] = { via = o.via } end
    end
    local out, ids, seen, vias = {}, {}, {}, {}
    for _, e in ipairs(list or {}) do
        local h = hold[tostring(e.id)]
        local first = h and A.SaidShipName(p, spoken, e.name)
        -- CLAUDE 582: named by its ID code it is named beyond doubt (aic_orders.lua SaidShipId); by name only when the name is unique
        local byId = h and A.SaidShipId(p, e.id)
        if h and not seen[e.id] and (byId or (first and A.OwnShipPick(list, first) == e.id)) then
            seen[e.id] = true
            ids[#ids + 1] = e.id
            local where = (e.sector and e.sector ~= "") and (", now in " .. tostring(e.sector)) or ""
            local label = byId and (tostring(e.name) .. " " .. tostring(e.id)) or first:gsub("^%l", string.upper)
            if h.direct then
                out[#out + 1] = "the " .. label .. " = " .. tostring(e.name) .. " (" .. e.id .. ")" .. where
                    .. ", an officer seated directly under you"
                nDirect = nDirect + 1
            else
                out[#out + 1] = "the " .. label .. " = " .. tostring(e.name) .. " (" .. e.id .. ")" .. where
                    .. ", under your officer " .. officer(h.via)
                if not vias[h.via.id] then vias[h.via.id] = true ; vias[#vias + 1] = tostring(h.via.id) end
            end
        end
    end
    if #out == 0 then return "", ids end
    if mode == "plan" then
        -- 563: his own review. Live 562 the Commodore read these ships as "not under your command", reported "our assets cannot
        -- execute the recall", then wrote the ship to be moved in "target" with everybody in "who".
        return "\nSHIPS YOUR MISSION NAMES THAT ANSWER TO YOU (engine facts - they ARE within your command, through the corps"
            .. " chain): " .. table.concat(out, "; ") .. "."
            .. ((#vias > 0) and (" A ship under one of your officers is tasked through that officer, as ONE mission that names every"
                .. " ship of his it concerns: {\"verb\":\"delegate\",\"who\":\"" .. vias[1] .. "\",\"text\":\"<what the mission wants"
                .. " of those ships, naming each>\"}.") or "")
            .. ((nDirect > 0) and (" A ship seated directly under you takes the order itself: {\"verb\":\"goto_sector\",\"who\":\"<its"
                .. " ID>\",\"sector\":\"<name>\"}.") or "")
            .. " The ship that is to move goes in \"who\" or in the mission text - never in \"target\". Never report that these ships"
            .. " are beyond your command or that you lack the assets for them: the chain gives them to you.", ids
    end
    return "\nSHIPS THE COMMANDER JUST NAMED THAT ANSWER TO YOU (engine facts - they ARE within your command, through the corps"
        .. " chain): " .. table.concat(out, "; ") .. "."
        .. ((#vias > 0) and (" An order for a ship under one of your officers goes to that officer: \"delegate to " .. vias[1]
            .. ": <what the commander wants, naming the ship>\". Never answer that such a ship is outside your authority. If you told the"
            .. " commander before that one of these ships was not under your command, that was a mistake - say so plainly and act on"
            .. " the order now. When he wants several of them moved, give that officer ONE mission that names them all."
            .. " When you tell the commander whom you have tasked, give that officer's rank, name and post as written here, so he"
            .. " hears which link of the chain holds the order.") or ""), ids
end

-- 553: who sits further down, by the report who holds them - and what to do with an order for one of them
function AI_Influence.AuthChainBelowText(ctx, said)
    local A = AI_Influence
    if tonumber(A.AUTH.mission) ~= 1 then return "" end
    local below = A.AuthChainBelow(ctx)
    if #below == 0 then return "" end
    -- 554 (measured on the live registry: 19 ships sat below the Admiral, the list stopped at 12, and the two ships the commander
    -- named were not on it - so he refused): the ships the commander just named come first; up to 40 are listed, the rest counted
    local low = " " .. tostring(said or ""):lower() .. " "
    local function named(o)
        return (o.id ~= "" and low:find(o.id:lower(), 1, true)) or (o.ship ~= "" and low:find(o.ship:lower(), 1, true))
            or (o.name ~= "" and low:find(o.name:lower(), 1, true))
    end
    local sorted = {}
    for _, o in ipairs(below) do if named(o) then sorted[#sorted + 1] = o end end
    for _, o in ipairs(below) do if not named(o) then sorted[#sorted + 1] = o end end
    local order, by = {}, {}
    for _, o in ipairs(sorted) do
        local k = o.via.id
        if not by[k] then by[k] = { via = o.via, names = {}, more = 0 } ; order[#order + 1] = by[k] end
        if #by[k].names < 40 then by[k].names[#by[k].names + 1] = ((o.ship ~= "") and (o.ship .. " ") or "") .. o.id
        else by[k].more = by[k].more + 1 end
    end
    local parts = {}
    for _, g in ipairs(order) do
        parts[#parts + 1] = "under " .. g.via.name .. " " .. g.via.id .. ": " .. table.concat(g.names, ", ")
            .. ((g.more > 0) and (" and " .. g.more .. " more") or "")
    end
    return " FURTHER DOWN YOUR CHAIN (their own commander tasks them, not you): " .. table.concat(parts, "; ")
        .. ". When the commander wants one of those ships tasked, it IS within your command - never refuse it as outside your"
        .. " authority: hand it to the officer above that ship (\"delegate to " .. order[1].via.id
        .. ": <what the commander wants, naming the ship>\")."
end
function AI_Influence.AuthChainBlock(ctx, said, session)
    local A = AI_Influence
    local subjectText = chainReportSubjectText(said, session)
    local under = A.AuthChainUnder(ctx, subjectText ~= nil)
    if type(said) == "string" and said ~= "" and type(ctx) == "table" and tostring(ctx.real_facid or "") == "player" then   -- 554
        log("AUTH CHAIN view: " .. #under .. " nearest report(s), " .. #A.AuthChainBelow(ctx) .. " further down, mission=" .. tostring(A.AUTH.mission)
            .. ((#under == 0) and (" - none because " .. A.AuthChainWhy(ctx)) or ""))
    end
    if #under == 0 then return "" end
    local subject = subjectText and A.AuthChainMatch(subjectText:gsub("\226\128\153", "'"):gsub("'s%f[%A]", ""), under, true)
    local reportNames = subject and chainReportNames(subject)
    local rows = {}
    for _, o in ipairs(under) do
        local title, posting = chainTitleAndPosting(o.census, o.tok)
        rows[#rows + 1] = title .. " " .. o.name .. ", " .. ((o.ship ~= "") and (o.ship .. " ") or "") .. o.id
            .. (posting and (" (" .. posting .. ")") or "")
            .. ((o.subs > 0) and (", commanding " .. o.subs .. " ship" .. ((o.subs == 1) and "" or "s") .. " besides his own")
                or ((o.reports > 0) and ", no ships in his formation" or ", his own ship only - order it directly"))
            .. ((o.reports > 0) and (", " .. o.reports .. " officer" .. ((o.reports == 1) and " reports" or "s report")
                .. " to his corps post" .. ((o == subject and reportNames) and (", including " .. reportNames) or "")
                .. " - he plans their tasks") or "")
            .. ((ctx and ctx._reviewPriority and A.OrderPriorityTag) and (", current order=" .. tostring(o.census.order or "unknown") .. A.OrderPriorityTag(o.census,ctx)) or "")
    end
    -- AUTH-AC e (live: "RXO-385 cannot patrol as it has no vessels assigned" - the row read "no ships of his own"): the examples
    -- follow who is there - a direct order for any of them, a mission only for an officer who commands ships
    local single, many
    for _, o in ipairs(under) do
        if o.subs > 0 or o.reports > 0 then many = many or o else single = single or o end
    end
    local ex = single or many
    return "\n\nOFFICERS SEATED UNDER YOU (the corps chain - they answer to you, beyond your own fleet above): "
        .. table.concat(rows, "; ") .. ". Any of them takes your orders by name or ship ID - give the order itself (\"order "
        .. ex.id .. " to patrol <sector>\"). A single-ship officer flies the order himself; a commander uses the delegation setting."
        .. ((tonumber(A.AUTH.mission) == 1 and many) and (" An officer commanding ships or officers through his corps post may instead be handed a"
            .. " mission (\"delegate to " .. many.id .. ": <the mission>\"): it is HIS mission, he plans it for his ships and officers.") or "")
        .. " It adds no ship to your own command. Tasking an officer seated under you is NOT taking ships: they are already yours"
        .. " through the chain, and your post's ship allowance is not touched by it."
        .. ((type(said) == "string" and said ~= "") and A.AuthChainBelowText(ctx, said) or "")   -- 553: in a conversation only; an officer's own review is unchanged
        .. chainReportAnswer(subject, reportNames)
end

-- AUTH-AC f (live: Mumi Lu refused "order RXO-385 to patrol" - the manual's CHAIN OF COMMAND rule said "You may ONLY name ships
-- you actually command ... If you command nobody, say so plainly"): the rule's own exception, in the rule, when the corps chain
-- seats officers under him. "" otherwise - the manual byte for byte as before.
function AI_Influence.AuthChainNote(ctx)
    local under = AI_Influence.AuthChainUnder(ctx)
    if #under == 0 then return "" end
    local ids = {}
    for _, o in ipairs(under) do ids[#ids + 1] = o.id end
    return " The OFFICERS SEATED UNDER YOU (the corps chain, listed with your fleet: " .. table.concat(ids, ", ") .. ") ARE ships you"
        .. " command for this rule, even when you have no fleet of your own: name one in \"who\" by his ship ID and the engine carries"
        .. " the order out - an officer with only his own ship flies it himself (a patrol is a patrol)."
end

-- CLAUDE (Codex paused) 581 RANK-STYLE-1 (live 580: the briefing said "Acting Captain Bolo Bo" three times and the officer still
-- answered "Bolo Bo, Lieutenant" from his own earlier lines): asked who reports to him, their ranks, or how he addresses them,
-- the titles of the officers seated under him ride on the Commander's own line - one rule (chainTitleAndPosting -> RankStyle)
function AI_Influence.ChainTitlesFor(ctx, text)
    local q = " " .. tostring(text or ""):lower():gsub("[^%w]+", " ") .. " "
    -- 638 (live 2026-11-13: "Report." made her recite the list - "... are all present and reporting to me"): " report" alone is an
    -- order to report; the people who report TO her are asked about in these forms
    local people = q:find(" reports to ", 1, true) or q:find(" report to you ", 1, true) or q:find(" reporting to ", 1, true)
        or q:find(" who report ", 1, true) or q:find(" who reports ", 1, true)
    if not (people or q:find(" rank", 1, true) or q:find(" address", 1, true) or q:find(" title", 1, true)
        or q:find(" officers ", 1, true) or q:find(" under you ", 1, true) or q:find(" subordinate", 1, true)) then return nil end
    local under = AI_Influence.AuthChainUnder(ctx)
    if #under == 0 then return nil end
    local rows = {}
    for _, o in ipairs(under) do
        local title = chainTitleAndPosting(o.census, o.tok)
        rows[#rows + 1] = tostring(title) .. " " .. tostring(o.name)
    end
    return "HOW THE OFFICERS WHO REPORT TO YOU ARE ADDRESSED (the Corps record, this moment): " .. table.concat(rows, "; ")
        .. ". Put exactly these titles before their names; an earlier line of yours that titles them otherwise is out of date"
end

-- the order loop's question: is the officer this step names one the corps chain gives him? true = st rewritten for him
local function leafOrderSector(rest)
    local sec = rest:gsub("^[Tt]he%s+", ""):gsub("^[Ss]ector%s+", "")
    sec = sec:match("^(.-)%s+and%s") or sec
    local body = sec:gsub("[%s%.,;:!%?]+$", "")
    for _, ending in ipairs({" then report back", " then report to your superior", " then report to me",
        " then report back to me", " then report back to your superior"}) do
        if body:lower():sub(-#ending) == ending then sec = body:sub(1,-#ending-1); break end
    end
    -- Location grammar only: retain the complete place before a duration clause,
    -- including names containing "for" and decimal durations before punctuation.
    -- Quantity values/ON/OFF/typed precedence remain with the existing caller.
    local place, tail = sec:match("^(.*)%s+[Ff][Oo][Rr]%s+(.+)$")
    if place then
        local n = tail:lower():gsub("(%d)(%a)", "%1 %2"):gsub("[%s%.,;:!%?]+$", "")
        for _, unit in ipairs({"min","mins","minute","minutes","hr","hrs","hour","hours"}) do
            if n:match("^.+%s+" .. unit .. "$") then sec = place; break end
        end
    end
    return (sec:match("^(.-)[,%.;:]") or sec):gsub("%s+$", "")
end
function AI_Influence.AuthChainStep(st, ctx)
    local A = AI_Influence
    if type(st) ~= "table" or type(ctx) ~= "table" then return false end
    local o = A.AuthChainMatch(st.who, A.AuthChainUnder(ctx))
    if not o and tonumber(A.AUTH.mission) == 1 then
        -- 553: a ship further down his chain - the order goes to the nearest report whose post holds it, as that officer's mission
        local deep = A.AuthChainMatch(st.who, A.AuthChainBelow(ctx))
        if deep then
            local was = tostring(st.who)
            local mt = A.AuthMissionText(st)
            -- 563: the ship is named once (ChainTargetShip has already written "for <ship> <id> itself")
            st.text = mt:find(deep.id, 1, true) and mt or (mt .. " - for " .. ((deep.ship ~= "") and (deep.ship .. " ") or "") .. deep.id)
            st.verb, st.who = "delegate", deep.via.id
            st.target = nil   -- 563: it is in the mission's words now; left behind, MD looked for a STATION of that name and rejected the mission
            ctx._authChain = ctx._authChain or {}
            local seen = false
            for _, x in ipairs(ctx._authChain) do if x == deep.via.id then seen = true end end
            if not seen then ctx._authChain[#ctx._authChain + 1] = deep.via.id end
            log("AUTH CHAIN [" .. was .. "] -> " .. deep.name .. " (" .. deep.ship .. " " .. deep.id .. ") sits below " .. deep.via.name
                .. " (" .. deep.via.id .. "): passed down as his mission - " .. tostring(st.text))
            return true
        end
    end
    if not o then return false end
    local verb = tostring(st.verb or ""):lower()
    local spoken = tostring(st.who)
    -- AUTH-AC e (live: "RXO-385 commands no ships; it takes orders, not a mandate"): the player's own "delegate to <ID>: patrol
    -- <sector>" to an officer with only his own ship names the order itself - "<patrol|explore> <sector>" becomes that order
    if verb == "delegate" and o.subs == 0 and o.reports == 0 then
        local w, rest = tostring(st.text or ""):match("^%s*(%a+)%s+(.-)%s*$")
        w = w and w:lower() or ""
        if (w == "patrol" or w == "explore") and rest and rest ~= "" then
            local sec = leafOrderSector(rest)
            if sec ~= "" then
                st.verb, st.sector, st.text = w, sec, nil
                verb = w
            end
        end
    end
    -- AUTH-AC d: an element leader in a fighter holds his mission too (MD #514 exempts the chain's approved officers)
    if verb ~= "delegate" and tonumber(A.AUTH.mission) == 1 and (o.subs > 0 or o.reports > 0) then
        st.text = A.AuthMissionText(st)
        st.verb = "delegate"
        st.target = nil   -- 563: in the mission's words now (live 562: "delegate REJECTED - station did not resolve: [] idcode=[GNF-273]")
    end
    st.who = o.id
    ctx._authChain = ctx._authChain or {}
    local seen = false
    for _, x in ipairs(ctx._authChain) do if x == o.id then seen = true end end
    if not seen then ctx._authChain[#ctx._authChain + 1] = o.id end
    log("AUTH CHAIN [" .. spoken .. "] -> " .. o.name .. " (" .. o.ship .. " " .. o.id .. "), seated under this commander: "
        .. ((tostring(st.verb):lower() == "delegate") and ("his mission - " .. tostring(st.text or "")) or ("ordered directly - " .. tostring(st.verb))))
    return true
end

-- CODEX RESCUE-STALL: an explicit ship to deploy is an actor, not every ship a mission mentions.
-- Conservative command-clause grammar only. Rescue/escort targets, reports and negated instructions are not actors.
local DELEGATE_ACTOR = { deploy=true, dispatch=true, commit=true, use=true, send=true, task=true, order=true }
local DELEGATE_TARGET = { to=true, at=true, ["in"]=true, into=true, against=true, towards=true, toward=true,
    near=true, from=true, ["for"]=true, about=true, with=true, of=true, report=true, message=true, status=true,
    position=true, location=true, intelligence=true, signal=true, warning=true, reply=true, ["then"]=true,
    ["not"]=true, never=true, without=true, except=true, excluding=true, ["but"]=true, leave=true, keep=true }
local DELEGATE_REFERENCE = { status=true, report=true, position=true, location=true, intelligence=true, signal=true, orders=true }
function AI_Influence.AuthDelegationActors(text)
    local out, seen = {}, {}
    for clause in tostring(text or ""):sub(1,900):lower():gmatch("[^;%.!?]+") do
        clause=clause:gsub("^%s*please%s+", "")
        local first=clause:match("^%s*(%a+)%s+")
        if DELEGATE_ACTOR[first] then
            local words={};for word in clause:gmatch("[%w%-']+") do words[#words+1]=word end
            for i=2,#words do
                local w=words[i]
                if DELEGATE_TARGET[w] then break end
                if w:match("^%a%a%a%-%d%d%d$") and not DELEGATE_REFERENCE[words[i+1]] then
                    local id=w:upper()
                    if not seen[id] then seen[id]=true;out[#out+1]=id end
                end
            end
        end
    end
    return out
end
-- Known own actors must answer to the recipient. Read the same current native/Corps projection as the briefing;
-- no reparenting, asset transfer or silent rerouting. Unknown references retain the native resolver's existing policy.
function AI_Influence.AuthDelegationAssetBlock(recipient, text)
    local A=AI_Influence
    local actors=A.AuthDelegationActors(text)
    if #actors==0 then return nil end
    local rows=type(A._corpsOfficersAll)=="table" and A._corpsOfficersAll or {}
    local byId={};for _,r in ipairs(rows) do if r.id then byId[tostring(r.id):upper()]=r end end
    local target=byId[tostring(recipient or ""):upper()]
    if not target then return nil end
    local force={ [tostring(target.id):upper()]=true }
    local readable=type(A.ForceFormation)=="function"
    local function formation(id)
        if not readable then return end
        local ok,ids=pcall(A.ForceFormation,rows,id)
        if not ok or type(ids)~="table" then readable=false;return end
        for k in pairs(ids) do force[tostring(k):upper()]=true end
    end
    formation(target.id)
    if tonumber(A.AUTH.byChain)==1 and A.AuthReviewContext then
        local c=A.AuthReviewContext({cmdid=target.id,cmdrseed=target.seed})
        if c then
            for _,list in ipairs({A.AuthChainUnder(c),A.AuthChainBelow(c)}) do
                for _,o in ipairs(list) do force[tostring(o.id):upper()]=true;formation(o.id) end
            end
        end
    end
    for _,id in ipairs(actors) do
        local actor=byId[id]
        if actor and not force[id] then
            local who=tostring(target.name or target.ship or target.id)
            if not readable then return "The ships that answer to "..who.." are not confirmed. No mission was passed on." end
            return tostring(actor.ship or id).." "..id.." is not under "..who.."'s command. No mission was passed on."
        end
    end
    return nil
end
-- END CODEX RESCUE-STALL

-- Bind approvals to the current registry and actor seed at dispatch, never to the model's text.
-- chmi is narrower than chi: only a captain with present corps reports may hold a zero-formation mandate.
function AI_Influence.AuthChainPayload(p, ctx, confirmed)
    if type(p) ~= "table" or type(ctx) ~= "table" then return p end
    local wanted, ids, missions = {}, {}, {}
    if confirmed then
        -- CODEX RELIEF-7: recheck only the seats covered by the held re-form decision.
        for i = 1, tonumber(p.chn) or 0 do
            local id = p["chi" .. i]
            if id then wanted[id] = true end
            p["chi" .. i] = nil
        end
        for i = 1, tonumber(p.chmn) or 0 do p["chmi" .. i] = nil end
        p.chn, p.chmn, p.chseed, p.chself = nil, nil, nil, nil
    else
        for _, id in ipairs(ctx._authChain or {}) do wanted[id] = true end
    end
    local under = AI_Influence.AuthChainUnder(ctx)
    if #under > 0 then
        p.chseed = tostring(ctx.seed or ctx.npc_seed or "")
        p.chself = 1   -- the speaker's own real mandate needs the same corps-only review watch
    end
    for _, o in ipairs(under) do
        if wanted[o.id] or (p.wingall == 1 and not confirmed) then
            ids[#ids + 1] = o.id
            if o.reports > 0 then missions[#missions + 1] = o.id end
        end
    end
    if #ids > 0 then
        p.chn = #ids
        for i, id in ipairs(ids) do p["chi" .. i] = id end
        p.chmn = #missions
        for i, id in ipairs(missions) do p["chmi" .. i] = id end
    end
    -- CODEX RESCUE-STALL: preserve the existing investigation refusal; db is backend-derived in both cases.
    for i=1,tonumber(p.n) or 0 do
        if tostring(p["v"..i]):lower()=="delegate" and (not p["db"..i] or p["db"..i]=="") then
            p["db"..i]=AI_Influence.AuthDelegationAssetBlock(p["h"..i],p["op"..i])
        end
    end
    return p
end

-- MD identifies the reviewer by ship AND pilot. Never borrow the last conversation's identity.
local function freshPatrolTask(f)
    if tostring(f.fresh or "") ~= "1" or not AI_Influence.ExtractHints then return nil end
    local task = tostring(f.plan or ""):gsub("^%s*OPERATION%s+.-%s*//%s*", "")
    local low = task:lower():match("^%s*(.-)%s*$")
    if not low:match("^patrol%s+") or not low:find("%f[%a]for%f[%A]") then return nil end
    -- Do not turn another phase, a condition, or a review interval into every ship's lifetime.
    for _, w in ipairs({ "phase", "then", "if", "unless", "when", "after", "before", "every", "until" }) do
        if low:find("%f[%a]" .. w .. "%f[%A]") then return nil end
    end
    local mins = AI_Influence.ExtractHints(task).mins
    if not mins then return nil end -- OFF, ambiguous quantities and multiple durations stay with the model
    return { text = task, minutes = math.floor(math.max(5, math.min(120, mins))) }
end
function AI_Influence.ReviewTaskMinutes(ctx)
    local task = type(ctx) == "table" and ctx._reviewPatrol
    return AI_Influence.ORDER_LITERAL_HINTS ~= false and task and task.minutes or nil
end
function AI_Influence.AuthReviewContext(f)
    if type(f) ~= "table" or tostring(f.cmdrseed or "") == "" then return nil end
    local ctx = { npc_seed = tostring(f.cmdrseed), npc_owned = "1", real_facid = "player",
        npc_ship = f.ship, fleet = f.roster, role = "fleet commander", psector = tostring(f.sector or "") }
    local tok = AI_Influence.ResolveNpcToken(ctx)
    local o = chainRoster()[tok]
    if not o or tostring(o.id) ~= tostring(f.cmdid or "") then return nil end
    ctx._reviewPatrol = freshPatrolTask(f)
    ctx._reviewPriority = AI_Influence.OrderPriorityReview and AI_Influence.OrderPriorityReview(f) or nil
    -- CODEX order priority: native self facts, independent of the subordinate roster.
    ctx._reviewShip = tostring(f.cmdid or "")
    ctx._reviewSelf = tostring(f.self or "")
    ctx._reviewFresh = tostring(f.fresh or "") == "1"
    return ctx
end
-- CLAUDE (Codex paused) 563: BEFORE "all" is spread over his roster - the ship written in "target" (ChainTargetShip) and the
-- officer named only in a mission's words (DelegateWho, 560). -> how many steps were repaired
local SPREAD_STAY = { hold = true, patrol = true, weapons_free = true, cover = true }
function AI_Influence.AuthReviewPrepare(orders, ctx)
    local n = 0
    if type(ctx) ~= "table" or type(orders) ~= "table" then return n end
    for _, o in ipairs(orders) do
        if type(o) == "table" then
            local id = AI_Influence.ChainTargetShip(o, ctx)
            if id then
                n = n + 1
                log("REVIEW TARGET SHIP: an order for nobody in particular whose target was " .. id .. ", a ship in his chain, is an order for that ship")
            end
            local dw = AI_Influence.DelegateWho(o, ctx)
            if dw then
                n = n + 1
                log("REVIEW DELEGATE WHO: a mission with no officer named goes to " .. dw .. " (named in its own words, or his only officer)")
            end
            -- CLAUDE (Codex paused) 567, live 566 (a ship lost): an order for EVERYONE that keeps ships in a named sector is marked
            -- here, before "all" is spread; AuthReviewOrders then leaves out the corps officers who are somewhere else
            local w = tostring(o.who or ""):lower()
            if SPREAD_STAY[tostring(o.verb or ""):lower()] and tostring(o.sector or ""):gsub("%s", "") ~= ""
               and (w:find("all", 1, true) or w:find("every", 1, true) or w == "ships" or w == "fleet") then
                o._spread = true
            end
        end
    end
    return n
end
function AI_Influence.AuthReviewOrders(orders, ctx)
    if ctx then
        ctx._authChain = nil
        -- CLAUDE (Codex paused) 567, live 566: "hold in Argon Prime" for everyone was handed to an officer in another sector as his
        -- mission; he set off through hostile space and the ship was lost. An order for everyone reaches those who are there.
        if type(orders) == "table" then
            local under, kept, dropped = nil, {}, 0
            for _, o in ipairs(orders) do
                local keep = true
                if type(o) == "table" and o._spread then
                    o._spread = nil
                    under = under or AI_Influence.AuthChainUnder(ctx)
                    local off = AI_Influence.AuthChainMatch(o.who, under)
                    local at = (off and type(off.census) == "table") and tostring(off.census.sector or "") or ""
                    local want = tostring(o.sector or "")
                    if off and at ~= "" and want ~= "" and at:lower() ~= want:lower() then
                        keep, dropped = false, dropped + 1
                        log("REVIEW SPREAD: \"" .. tostring(o.verb) .. " in " .. want .. "\" for everyone is not handed to " .. tostring(off.name)
                            .. " (" .. tostring(off.id) .. ") - he is in " .. at .. "; an order for everyone reaches those who are there")
                    end
                end
                if keep then kept[#kept + 1] = o end
            end
            if dropped > 0 then orders = kept end
        end
        for _, o in ipairs(orders or {}) do
            local mins = AI_Influence.ReviewTaskMinutes(ctx)
            if mins and type(o) == "table" then
                local sector = tostring(o.sector or "") ~= "" and tostring(o.sector) or tostring(ctx.psector or "")
                if tostring(o.verb or ""):lower() == "patrol" and tonumber(o["until"]) == nil
                    and o.standing ~= true and tostring(o.standing) ~= "true" and sector ~= ""
                    and words(ctx._reviewPatrol.text):find(words(sector), 1, true) then
                    o["until"] = mins
                    log("REVIEW HINT until=" .. mins .. "min from the fresh patrol mission (model omitted it)")
                end
            end
            AI_Influence.AuthChainStep(o, ctx)
        end
        -- 563: one mission per officer here too (559) - two ships below the same report are one mission for him
        if type(orders) == "table" then
            local mg = AI_Influence.MergeDelegates(orders)
            if mg > 0 then log("REVIEW DELEGATE MERGE " .. mg .. " mission step(s) for an officer who already had one in this review were joined into it") end
        end
    end
    return orders
end
-- Direct reports also reach the existing busy/player-task/economic guards. Counts stay native.
function AI_Influence.AuthReviewRoster(roster, ctx)
    local rows, ids = { tostring(roster or "") }, {}
    for id in tostring(roster or ""):gmatch("%u%u%u%-%d%d%d") do ids[id] = true end
    for _, o in ipairs(ctx and AI_Influence.AuthChainUnder(ctx) or {}) do
        if not ids[o.id] then
            local c = o.census
            local role = c.purpose == "mine" and "miner" or c.purpose == "trade" and "trader" or o.fighter and "fighter" or "other"
            rows[#rows + 1] = o.id .. " " .. o.ship .. " (" .. role .. ") order=" .. tostring(c.order or "unknown")
                .. (c.idle and " IDLE" or "") .. (AI_Influence.OrderPriorityTag and AI_Influence.OrderPriorityTag(c, ctx) or (c.pt and " PLAYER-TASKED" or ""))
            ids[o.id] = true
        end
    end
    return table.concat(rows, "; ")
end

-- CODEX native334: a review offers a mission only to a recorded force commander.
-- This is a briefing, never dispatch authority; native admission still rechecks it.
function AI_Influence.ReviewDelegationMenu(f, ctx)
    local A, ids, seen = AI_Influence, {}, {}
    f = type(f) == "table" and f or {}
    local function add(id)
        id = tostring(id or "")
        if id ~= "" and id ~= tostring(f.cmdid or "") and not seen[id] then
            seen[id] = true; ids[#ids + 1] = id
        end
    end
    -- Fleet_roster's explicit capacity marker is engine-produced. A count of the
    -- reviewer's ships, a rank or an ordinary hull name proves no child command.
    for _, row in ipairs(A.FleetManifest and A.FleetManifest({ fleet = f.roster }) or {}) do
        local id = row:match("^%s*(%u%u%u%-%d%d%d)%s")
        local n = tonumber(row:match("%[OFFICER commanding (%d+) ships[^%]]* %- task him with delegate%] order=")) or 0
        if n > 0 and not row:find(" (fighter)", 1, true) then add(id) end
    end
    -- The existing scoped corps owner also supplies the native small-ship and
    -- zero-formation exceptions; an unseated fighter cannot borrow them.
    for _, o in ipairs(A.AuthChainUnder and A.AuthChainUnder(ctx) or {}) do
        if o.subs > 0 or o.reports > 0 then add(o.id) end
    end
    table.sort(ids)
    if #ids == 0 then
        return " No listed officer is confirmed to command a force for a mission. Give direct ship orders; do not use delegate."
    end
    return " delegate (who = one of " .. table.concat(ids, ", ")
        .. "; text = your mission to that officer; that officer plans for their force)."
        .. " All other listed ships take direct orders. Do not reissue a mission already in force."
end
-- END CODEX AUTH-AC nested command repair

-- CODEX command precedence: echo only the engine's original mission generation
-- and pilot identity. Model output never supplies these dispatch credentials.
function AI_Influence.ReviewPayload(p, f)
    if type(p) ~= "table" or type(f) ~= "table" then return p end
    p.prcheck = 1
    p.prrev = tonumber(f.prrev)  -- missing/malformed fails closed in MD
    p.prseed = tostring(f.cmdrseed or "")
    -- CODEX DEC98: native mission identity, never a proposed model field.
    p.prmid = tostring(f.mid or "")
    return p
end
log("aic_mandate.lua loaded")
