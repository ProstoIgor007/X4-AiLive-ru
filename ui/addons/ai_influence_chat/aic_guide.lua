-- aic_guide.lua - ONBOARD-1 GETTING STARTED (Ken 2026-11-12: "an introduction window or gameplay ... bring them through all the
-- features and explain how things work ... people not understanding the mod ... not knowing much about the military"; ledger
-- ONBOARD-1 answered "implement those changes, I approve this plan"). Three things, one owner:
--   YOUR FIRST DAYS   nine things to do, each ticked by the REAL event (a channel opened, a reply heard, an order's outcome, a
--                     roll made, a screen read) - never by a button that says done
--   THE GUIDE         one short page per part of the mod: what it is, how to start, where it lives, its settings
--   IN PLAIN WORDS    every service word the mod uses, for someone who never served (DOCTRINE's own list is read in, not copied)
-- SETTINGS > OTHER > INTERFACE "Getting started": FIRST DAYS* (tasks tracked, a notice as each is done) / GUIDE ONLY (the pages and
-- the words; nothing tracked, no notice) / OFF (no page, no notice, nothing stored). Once per save: card "aic_guide" { done = {} }.
-- No order, no money: it only watches what the player did. The screen is aic_guide_ui.lua. ASCII only.
-- 642 SLICE 2 (same ruling: "the second-in-command's voiced call for each task"): under FIRST DAYS the commander's second-in-command
-- writes as each task is done - what to try next, how, and why it matters to them (A.Voice family "guide", one call per task, at most
-- ten on a save, counted under the governor's voices). NOTICES ONLY (3) keeps the nine tasks and the short notice and spends nothing.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][GUIDE] " .. tostring(m)) end end
local function s(v) return tostring(v or "") end

A.GUIDE = A.GUIDE or {}
if A.GUIDE.mode == nil then A.GUIDE.mode = 1 end   -- "Getting started" 1 FIRST DAYS* / 3 NOTICES ONLY / 2 GUIDE ONLY / 0 OFF
A.VOICE_FAMILY = A.VOICE_FAMILY or {}   -- 642: a person writing to you (aic_voice.lua reads the table; either file may load first)
A.VOICE_FAMILY.guide = A.VOICE_FAMILY.guide or { tier = "person", cat = "conv" }
A._guide = A._guide or { read = false, done = {}, fin = false, shown = false }
local TOKEN = "aic_guide"

-- ---------------------------------------------------------------- YOUR FIRST DAYS
-- k = the key the real event marks; tab = the screen SHOW ME opens (nil: it is done out in space);
-- did (642) = what the commander did, as the second-in-command would say it of them ("the commander has just ...")
A.GUIDE_TASKS = {
    { k = "hail", did = "hailed one of their own captains", name = "HAIL ONE OF YOUR CAPTAINS", tab = "CORPS",
      how = "Target one of your own ships and press CTRL+SHIFT+B. Or open CORPS, pick an officer and press HAIL.",
      why = "Everyone in this galaxy can be spoken to. Your own people are the place to start." },
    { k = "speak", did = "asked a captain something in their own words and had an answer", name = "ASK THEM SOMETHING IN YOUR OWN WORDS",
      how = "Type a question to the captain and press ENTER: where the captain is, what the captain makes of the ship, what the captain did before serving you. There are no keywords to learn.",
      why = "They answer from what they really know - their ship, their orders, their record with you. What they do not know, they say so." },
    { k = "order", did = "gave a captain an order by word and had the report of it", name = "GIVE AN ORDER BY WORD",
      how = "Tell a captain what to do in plain words: fly to a sector, trade there, hold here, escort that ship. Then wait for the report.",
      why = "The ship itself carries the order out. The report tells you what really happened, not what was promised." },
    { k = "corps", did = "read an officer's file", name = "READ AN OFFICER'S FILE", tab = "CORPS",
      how = "Open CORPS and pick anyone on the roster.",
      why = "Your officers hold ranks and posts. They earn a record, and can be promoted, decorated or tried. This is where you see them." },
    { k = "stranger", did = "hailed someone who is not of this fleet", name = "HAIL SOMEONE WHO IS NOT YOURS",
      how = "Target a station or another realm's ship and press CTRL+SHIFT+B.",
      why = "Managers, captains and leaders of other realms have aims of their own, and they remember how you dealt with them." },
    { k = "dice", did = "asked someone for something they were free to refuse", name = "ASK FOR SOMETHING THEY CAN REFUSE",
      how = "In that conversation press PERSUADE, make your case and press ENTER. A deal, a favour, a better price.",
      why = "Some things are decided by a roll. Your standing with them, what you offer and what you have done for them move the odds." },
    { k = "news", did = "read the news", name = "READ THE NEWS", tab = "NEWS",
      how = "Open NEWS.",
      why = "The galaxy acts while you are away. The press reports the wars, deals and losses, as far as word has travelled." },
    { k = "power", did = "looked over the account", name = "CHECK YOUR ACCOUNT", tab = "POWER",
      how = "Open POWER.",
      why = "Every credit that moves is booked here with who paid whom, and why. So are your contracts and what other realms owe you." },
    { k = "settings", did = "looked through the settings", name = "MAKE IT YOURS", tab = "SETTINGS",
      how = "Open SETTINGS and look through its five groups.",
      why = "Every part of AiLive has a control. Turn any of it down or off. Nothing here is required to play." },
}

-- ---------------------------------------------------------------- THE GUIDE: one page per part of the mod
A.GUIDE_PAGES = {
    { k = "talk", name = "TALKING TO PEOPLE",
      what = "Any captain, manager, officer or leader can be hailed and spoken to in your own words. They answer as themselves, from what they know and how they stand with you.",
      start = "Target a ship or station and press CTRL+SHIFT+B. When someone rings you, the same key answers; CTRL+SHIFT+K sends the caller away.",
      set = "SETTINGS > SOCIAL > CONVERSATION" },
    { k = "orders", name = "ORDERS BY WORD",
      what = "Tell your captains what to do in plain speech. The ship carries it out; you get a report of what really happened. An order that cannot be carried out is refused, with the reason.",
      start = "Hail one of your captains and say it: where to go, what to do there. Ask her what is on sale where she is, or who buys her cargo, and she reads you the local market. Send her to someone with a matter of yours - \"take this to the Admiral and bring me his answer\" - and she carries it as a message; the answer comes back with her. DOCTRINE shows how to write a fuller order.",
      tab = "DOCTRINE", set = "SETTINGS > MILITARY > ORDERS" },
    { k = "dice", name = "PERSUASION AND THE DICE",
      what = "Persuading, bribing, threatening, deceiving or recruiting someone is settled by a roll. The odds come from your standing, what you offer, and what you have done for them. A refusal names its reasons.",
      start = "In a conversation press PERSUADE (or BRIBE, THREATEN ...), then make your case.",
      set = "SETTINGS > SOCIAL > CONVERSATION" },
    { k = "corps", name = "YOUR OFFICER CORPS",
      what = "Your people hold ranks and posts. Service earns them a record; boards recommend promotions; honours and courts follow what they did. The memorial keeps each lost ship with what followed: who told you, the hearing, and who was aboard.",
      start = "Open CORPS. Pick a name to read the file; HAIL speaks to them.",
      tab = "CORPS", set = "SETTINGS > MILITARY > OFFICERS" },
    { k = "fleet", name = "THE FLEET",
      what = "Officers with a command and the operations they are running. In a fight, the battle tracker follows who is engaged and how it goes.",
      start = "Open FLEET. CTRL+SHIFT+J opens the battle tracker from anywhere.",
      tab = "FLEET", set = "SETTINGS > MILITARY > FLEET SERVICE" },
    { k = "doctrine", name = "DOCTRINE",
      what = "How your fleet does things: the form of an order, the ranks and what each may command, and the Code your officers are held to.",
      start = "Open DOCTRINE. The order sheet can be filled in and pasted into a conversation.",
      tab = "DOCTRINE", set = "SETTINGS > MILITARY > DOCTRINE" },
    { k = "realms", name = "THE REALMS",
      what = "Every realm is led by people who decide for themselves: who to fight, who to court, what to ask of you. DOSSIER shows where you stand with each.",
      start = "Open DOSSIER and pick a realm.",
      tab = "DOSSIER", set = "SETTINGS > POLITICAL > DIPLOMACY" },
    { k = "power", name = "POWER AND MONEY",
      what = "Your account, with every payment and who received it. Trade requests, supply contracts, loans, agreements between realms, and those sworn to you.",
      start = "Open POWER.",
      tab = "POWER", set = "SETTINGS > ECONOMIC > YOUR ACCOUNT" },
    { k = "influence", name = "INFLUENCE",
      what = "Councils weigh what they hear before they act. People have ties, grudges and stories running. Word - true or not - can move them. THE PEOPLE shows how each realm's people see you beside their own government.",
      start = "Open INFLUENCE.",
      tab = "INFLUENCE", set = "SETTINGS > POLITICAL > COUNCILS" },
    { k = "intel", name = "INTEL",
      what = "What you know, and how you came to know it. Your named agents bring word; secrets can leak; nobody knows what has not reached them.",
      start = "Open INTEL.",
      tab = "INTEL", set = "SETTINGS > POLITICAL > ESPIONAGE" },
    { k = "news", name = "THE NEWS",
      what = "The press writes up what really happened in the galaxy, in each paper's own voice. It is how you hear of events you did not see.",
      start = "Open NEWS.",
      tab = "NEWS", set = "SETTINGS > SOCIAL > THE PRESS" },
    { k = "gov", name = "GOVERNMENT",
      what = "Sectors you hold can be given governors, and offices of state can be filled. Those who hold them act within what you allow.",
      start = "Open GOVERNMENT once you hold a station with a manager.",
      tab = "GOVERNMENT", set = "SETTINGS > POLITICAL > GOVERNMENT" },
    { k = "reach", name = "PEOPLE REACH OUT TO YOU",
      what = "Officers ring with reports and requests. Station managers write when they need supplying, and thank you when your ships deliver. Routine messages go to the Logbook.",
      start = "Answer a ringing call with CTRL+SHIFT+B. Read routine messages in the map's Logbook. What managers have asked of you is listed under POWER, with a HAIL for each.",
      set = "SETTINGS > SOCIAL > CONVERSATION" },
    { k = "world", name = "THE WORLD",
      what = "What everyone knows before anyone speaks: the galaxy's story, public facts, traditions, your own past, and house rules for how it is all told.",
      start = "Open THE WORLD. The setup guide there can be opened again at any time.",
      tab = "WORLD", set = "SETTINGS > OTHER > INTERFACE" },
    { k = "think", name = "THINKING AND WHAT IT COSTS",
      what = "Characters think through the service you choose: the Player2 app on this PC, OpenRouter, or a server of your own. Councils, rivals and the press spend a set number of calls each hour. Your own conversations are never held back by it.",
      start = "The bar at the top of the hub shows this hour's use. Change the limit under THINKING.",
      tab = "SETTINGS", set = "SETTINGS > OTHER > THINKING" },
}

-- ---------------------------------------------------------------- IN PLAIN WORDS (DOCTRINE's own list is added at read time)
A.GUIDE_WORDS = {
    { k = "ACTING", v = "Holding a post for now, until someone is confirmed in it." },
    { k = "BOARD", v = "A group of senior officers who review people and recommend who is promoted, or who answers for a loss." },
    { k = "CFR", v = "Commissioned from the ranks: a sergeant made an officer." },
    { k = "CLEARANCE", v = "How secret a matter someone is trusted to be told." },
    { k = "CO", v = "Commanding officer: the captain in charge of a ship or a unit." },
    { k = "COMMENDATION", v = "A formal note of praise that stays on an officer's record." },
    { k = "COURT MARTIAL", v = "A military trial of one of your own people." },
    { k = "DOSSIER", v = "The file kept on a person or a realm." },
    { k = "FLAG OFFICER", v = "An admiral: an officer who commands many ships, not one." },
    { k = "HAIL", v = "To open a channel and speak to someone." },
    { k = "NCM", v = "Non-commissioned member: the crew and the sergeants, as distinct from officers." },
    { k = "NEED TO KNOW", v = "Told only to those whose job requires it." },
    { k = "OPORD", v = "Operation order: the full written order for an operation." },
    { k = "POST", v = "A job in the fleet with a name and a place: captain of a ship, commander of a wing. A person is posted to it." },
    { k = "ROSTER", v = "The list of everyone serving, by rank." },
    { k = "SEATED", v = "Holding a post right now." },
    { k = "SITREP", v = "Situation report: what is happening at this moment." },
    { k = "STANDING", v = "How a person or a realm regards you, from what you have done." },
    { k = "STANDING ORDERS", v = "Orders that stay in force until changed, such as when a ship may defend itself." },
    { k = "TACREP", v = "Tactical report: a short report of a contact or a fight." },
    { k = "TRIBUTE", v = "What a sworn realm pays the one it is sworn to." },
    { k = "VASSAL", v = "A realm sworn to another: it keeps its own rule, and owes loyalty and tribute." },
    { k = "XO", v = "Executive officer: the second-in-command, who runs the ship for the captain." },
}

-- ---------------------------------------------------------------- pure
-- is the page offered at all? are the first days tracked?
function A.GuideShown(mode) local m = tonumber(mode or A.GUIDE.mode) or 1; return m == 1 or m == 2 or m == 3 end
function A.GuideTracked(mode) local m = tonumber(mode or A.GUIDE.mode) or 1; return m == 1 or m == 3 end
-- 642: does the second-in-command tell it? FIRST DAYS only (NOTICES ONLY keeps the short notice and spends no thinking)
function A.GuideVoiced(mode) return (tonumber(mode or A.GUIDE.mode) or 1) == 1 end

-- pure: the task rows with their state -> rows, done count, the first task not done (nil: all done)
function A.GuideRows(state)
    local done = (type(state) == "table" and type(state.done) == "table") and state.done or {}
    local rows, n, nxt = {}, 0, nil
    for i, t in ipairs(A.GUIDE_TASKS) do
        local d = done[t.k] == true
        if d then n = n + 1 elseif not nxt then nxt = t end
        rows[i] = { k = t.k, name = t.name, how = t.how, why = t.why, tab = t.tab, done = d, n = i, did = t.did }
    end
    return rows, n, nxt
end

-- pure: mark one task in a state -> changed?, finished with this mark?  (an unknown key or a second mark changes nothing)
function A.GuideMarkIn(state, k)
    if type(state) ~= "table" then return false, false end
    state.done = type(state.done) == "table" and state.done or {}
    local known = false
    for _, t in ipairs(A.GUIDE_TASKS) do if t.k == k then known = true end end
    if not known or state.done[k] == true then return false, false end
    state.done[k] = true
    local _, n = A.GuideRows(state)
    local fin = (n == #A.GUIDE_TASKS)
    if fin then state.fin = true end
    return true, fin
end

-- pure: what a real event says was done
local function field(p, k) p = s(p); return p:match("|" .. k .. "=([^|]*)") or p:match("^" .. k .. "=([^|]*)") or "" end
-- a channel opened: always "hail"; "stranger" when the other side is not the player's own
function A.GuideFromOpen(p)
    local out = { "hail" }
    local fac = field(p, "real_facid")
    if fac ~= "" and fac ~= "player" then out = { "stranger" } end
    return out
end
-- an order's outcome: the player's own ship, an order the player gave (not one a commander passed down by itself)
function A.GuideFromOutcome(p)
    if field(p, "own") == "player" and field(p, "auto") ~= "1" then return { "order" } end
    return {}
end
-- a screen that was really open
local TAB_TASK = { CORPS = "corps", NEWS = "news", PRESS = "news", POWER = "power", POWERBOARD = "power", SETTINGS = "settings", SETTINGSBOARD = "settings" }
function A.GuideFromTab(tab) return TAB_TASK[string.upper(s(tab))] end
-- a line that carried a roll (aic_temper.lua's note names the tiers only when something was rolled or held)
function A.GuideFromDice(dnd)
    if type(dnd) ~= "table" or type(dnd.outcomes) ~= "table" then return false end
    for _, oc in pairs(dnd.outcomes) do if type(oc) == "table" and oc.tier and not oc.held then return true end end
    return false
end

-- pure: the notice for a finished task ("First days 3 of 9: READ THE NEWS. Next: CHECK YOUR ACCOUNT.")
-- told (642): the second-in-command is writing about what comes next, so the notice only names what was done
function A.GuideNotice(state, k, told)
    local rows, n, nxt = A.GuideRows(state)
    local name = ""
    for _, r in ipairs(rows) do if r.k == k then name = r.name end end
    if name == "" then return "" end
    local low = function(t) return s(t):sub(1, 1) .. s(t):sub(2):lower() end
    if not nxt then return "Your first days: all " .. #rows .. " done. The guide stays in the hub under THE WORLD." end
    if told then return "Your first days " .. n .. " of " .. #rows .. ": " .. low(name) .. "." end
    return "Your first days " .. n .. " of " .. #rows .. ": " .. low(name) .. ". Next: " .. low(nxt.name) .. "."
end

-- pure (642): what the second-in-command is given to tell. k = the task just done; nil = the opening, on a save where nothing is
-- done yet. -> { key, title, body (the plain words), facts, brief, must (the key chords the next task names) } or nil
function A.GuideLetter(state, k)
    local rows, n, nxt = A.GuideRows(state)
    local total, done = #rows, nil
    for _, r in ipairs(rows) do if r.k == k then done = r end end
    if k ~= nil and not (done and done.done) then return nil end
    if k == nil and not nxt then return nil end
    if k == nil and n > 0 then return nil end
    local low = function(t) return s(t):sub(1, 1) .. s(t):sub(2):lower() end
    -- probe642 (floor model, 10 letters): given the count and the task's name it wrote "Next Step: Query Your Captain", "one of the
    -- nine initial tasks", "You asked for a refusal" - so the deed is given as a deed, the count stays on the notice, and the words
    -- of a manual are refused
    local L = { key = "guide|" .. s(k ~= nil and k or "open"), must = {}, forbid = { "tasks", "next task", "first task", "tutorial", "objective" }, standing = false }
    L.about = (nxt and nxt.k) or k   -- 666 ONBOARD-LETTER-1: the task the letter speaks of (the next one; the last when all are done)
    -- 645 (live 643, Admiral Jackson, who does not trust the commander: "an overdue sign of initiative, though I remain skeptical of
    -- your judgment"): their manner stays their own, but a second-in-command wants the commander to succeed
    local OFFICER = " Speak as their officer, never as a manual: no 'task', 'step' or 'objective'. Whatever you think of them, you want this"
        .. " commander to do well - the fleet depends on it - so be of use to them: never judge or belittle what they did. Give the keys and"
        .. " the screen names exactly as written."
    if nxt then for chord in s(nxt.how):gmatch("CTRL%+SHIFT%+%u") do L.must[#L.must + 1] = chord end end
    -- (645, live 643: a must on "ENTER" refused "press Enter" twice and the plain words went out; the how now names the captain,
    -- which was the real cure for the officer demanding the report OF the commander)
    if k == nil then
        L.title = "Your first days in command"
        L.body = "First: " .. low(nxt.name) .. ". " .. nxt.how .. " " .. nxt.why
        L.facts = { "The commander has just taken command of this fleet and has not yet learned how it is run.",
                    "The first thing for the commander to try: " .. low(nxt.name) .. ".",
                    "How the commander does it: " .. nxt.how, "Why it matters: " .. nxt.why }
        L.brief = "You are the commander's second-in-command and these are their first days. Welcome them in a line, then tell them"
            .. " the first thing to try, how it is done and why it matters." .. OFFICER
    elseif nxt then
        L.title = "Your first days " .. n .. " of " .. total
        L.body = "Done: " .. low(done.name) .. ". Next: " .. low(nxt.name) .. ". " .. nxt.how .. " " .. nxt.why
        L.facts = { "The commander has just, for the first time, " .. s(done.did) .. ".",
                    "What the commander should try next (the commander does it; you only say how): " .. low(nxt.name) .. ".",
                    "How the commander does it: " .. nxt.how, "Why it matters: " .. nxt.why }
        L.brief = "You are their second-in-command, watching a new commander find their feet. Say in a few words what you make of what"
            .. " they just did - as you would, not as praise - then what is worth doing next, how it is done and why it matters." .. OFFICER
    else
        L.title = "Your first days: all " .. total .. " done"
        L.body = "All " .. total .. " done. The guide stays in the hub under THE WORLD."
        L.facts = { "The commander has now done everything worth doing in their first days; the last was that they " .. s(done.did) .. ".",
                    "The guide stays in the hub under THE WORLD, with a page for each part of the fleet's business and every service word in plain words." }
        L.brief = "The commander you walked through their first days now knows how this fleet is run. Say so in your own way, and"
            .. " where the guide stays if they want it again. Speak as their officer, never as a manual: no 'task', 'step' or 'objective'."
    end
    return L
end

-- pure: IN PLAIN WORDS - the mod's own words plus DOCTRINE's list, one entry per word, A to Z
function A.GuideWords(docTerms)
    local seen, out = {}, {}
    local function add(k, v) k = s(k):upper(); if k ~= "" and s(v) ~= "" and not seen[k] then seen[k] = true; out[#out + 1] = { k = k, v = s(v) } end end
    for _, w in ipairs(A.GUIDE_WORDS) do add(w.k, w.v) end
    for _, w in ipairs(type(docTerms) == "table" and docTerms or {}) do add(w.k, w.v) end
    table.sort(out, function(a, b) return a.k < b.k end)
    return out
end

-- ---------------------------------------------------------------- the save's card, and the marks
local function save()
    if A.StoreCard then A.StoreCard(TOKEN, { done = A._guide.done, fin = A._guide.fin and true or false, shown = A._guide.shown and true or false,
                                             letter = A._guide.letter }) end
end
-- 666 ONBOARD-LETTER-1 (Ken 2026-11-14 = A): the latest first-days letter stays readable on GETTING STARTED, under the task it
-- speaks of - a letter that arrived while the hub was open was easy to miss. Pure: a kept letter, or nil.
function A.GuideLetterKeep(about, from, text)
    local t = s(text):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if s(about) == "" or s(from) == "" or t == "" then return nil end
    return { about = s(about), from = s(from), text = t:sub(1, 900) }
end
-- pure: the letter to show under task k (nil: none kept, another task, or the guide is not shown)
function A.GuideLetterFor(state, k)
    local L = type(state) == "table" and state.letter or nil
    if type(L) ~= "table" or s(L.about) == "" or s(L.about) ~= s(k) or s(L.text) == "" or s(L.from) == "" then return nil end
    return L
end
-- pure: should a plain opening of the hub land on GETTING STARTED? Once a save; never on a guess about the save, never when OFF,
-- never once the first days are done
function A.GuideWanted(state, mode)
    state = state or A._guide
    return A.GuideShown(mode) and state.read == true and state.shown ~= true and state.fin ~= true
end
-- 642 slice 2: the commander's second-in-command writes it (aic_voice.lua: their manner, these facts only; the plain words when the
-- call is refused or late). false: nobody is seated, messages are set plain, or the setting says NOTICES ONLY - the notice says it all.
function A.GuideTell(state, k)
    if not (A.GuideVoiced() and A.Voice and A.VoiceWanted and A.VoiceWanted("guide", A.VOICE and A.VOICE.mode)) then return false end
    local sp = A.VoiceSeniorOfficer and A.VoiceSeniorOfficer()
    local L = A.GuideLetter(state, k)
    if not sp or not L then return false end
    local ok, sent = pcall(A.Voice, { family = "guide", speaker = sp, facts = L.facts, brief = L.brief, must = L.must, forbid = L.forbid, standing = L.standing, length = "3 to 5 sentences",
        plain = { title = L.title, body = L.body, sender = sp.name }, sender = sp.name, priority = "normal", key = L.key,
        -- 666 ONBOARD-LETTER-1: the words that went out are kept for the page (only on the save they were written for)
        onText = function(_, text)
            local kept = A.GuideLetterKeep(L.about, sp.name, text)
            if kept and A._guide.read == true then A._guide.letter = kept; save(); log("FIRST DAYS letter kept for the page: " .. kept.about) end
        end })
    if ok and sent == true then log("FIRST DAYS told by " .. s(sp.name) .. ": " .. L.key) end
    return ok and sent == true
end
function A.GuideMarkShown()
    A._guide.shown = true
    save()
    log("GETTING STARTED shown - it will not open by itself again on this save")
    if A.GuideTracked() and A._guide.fin ~= true then pcall(A.GuideTell, A._guide, nil) end   -- 642: the opening, once a save
end
-- the setup guide's DONE FOR NOW: on to GETTING STARTED when it is still wanted (nil: wherever the hub would go)
function A.GuideLand()
    local hub = rawget(_G, "AIC_Hub_Menu")
    if hub and hub.extraTabs and hub.extraTabs.GUIDE and A.GuideWanted() then A.GuideMarkShown(); return "GUIDE" end
    return nil
end
function A.GuideMark(k)
    local G = A._guide
    if not A.GuideTracked() or G.read ~= true or G.fin == true then return false end   -- never on a guess about the save
    local changed, fin = A.GuideMarkIn(G, k)
    if not changed then return false end
    save()
    local okT, told = pcall(A.GuideTell, G, k)   -- 642 slice 2
    local msg = A.GuideNotice(G, k, okT and told == true)
    log("FIRST DAYS done: " .. s(k) .. (fin and " - all done" or ""))
    if msg ~= "" then pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = msg }) end) end
    return true
end
local function markAll(list) for _, k in ipairs(list or {}) do A.GuideMark(k) end end

-- the conversation's reply callback: while "speak" is still open, note the first reply that really reached the chat.
-- Anything else (OFF, GUIDE ONLY, already done, card not read) -> the very same function comes back.
function A.GuideReplyTap(ctx, onReply)
    local G = A._guide
    if type(onReply) ~= "function" or not A.GuideTracked() or G.read ~= true or G.fin == true or G.done.speak == true then return onReply end
    return function(ok, text, ...)
        onReply(ok, text, ...)
        if ok and s(text):match("%S") then pcall(A.GuideMark, "speak") end
    end
end
-- a roll rode on the player's line (aic_providers.lua asks once per line)
function A.GuideOnDice(dnd) if A.GuideFromDice(dnd) then pcall(A.GuideMark, "dice") end end

-- read once at UI load; a save with no card starts clean
if A.LoadCard then
    pcall(A.LoadCard, TOKEN, function(card)
        local G = A._guide
        G.read = true
        G.done = (type(card) == "table" and type(card.done) == "table") and card.done or {}
        G.fin = (type(card) == "table" and card.fin == true)
        G.shown = (type(card) == "table" and card.shown == true)
        local kl = type(card) == "table" and type(card.letter) == "table" and card.letter or nil
        G.letter = kl and A.GuideLetterKeep(kl.about, kl.from, kl.text) or nil   -- 666 ONBOARD-LETTER-1
        local _, n = A.GuideRows(G)
        log("GUIDE read: " .. n .. " of " .. #A.GUIDE_TASKS .. " first-days tasks done on this save")
    end)
end

function A.GuideOnOpen(p) markAll(A.GuideFromOpen(p)) end
function A.GuideOnOutcome(p) markAll(A.GuideFromOutcome(p)) end
function A.GuidePoll()   -- a screen counts as read only while the hub really shows it
    local hub = rawget(_G, "AIC_Hub_Menu")
    if not hub or not hub.active or A._guide.fin == true or not A.GuideTracked() then return end
    local k = A.GuideFromTab(hub.tab)
    if k and A._guide.done[k] ~= true then A.GuideMark(k) end
end
if RegisterEvent then
    RegisterEvent("AIChat.open", function(_, p) pcall(A.GuideOnOpen, p) end)
    RegisterEvent("AIChat.order_outcome", function(_, p) pcall(A.GuideOnOutcome, p) end)
    RegisterEvent("AIChat.poll", function() pcall(A.GuidePoll) end)
end

log("aic_guide.lua loaded")
