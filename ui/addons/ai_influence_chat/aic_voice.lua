-- aic_voice.lua - VOICE-ALL (Ken 2026-11-07, standing ruling): every message the player sees is written by someone with a stake in it.
--   "do the whole mod, every templated NPC line - INCLUDING THE BRIEFING ... ANything that includes a player facing message ... must be
--    an LLM call, or a configuration so people can save tokens" / "I want drama and depth, not cookie cutter messages".
-- Code decides WHAT happened (the facts, the dice, the receipts); the speaker writes HOW they tell the commander, in their own manner,
-- from those facts only. Spec: Notion Systems & Work "VOICE-ALL" (4114618e d15b81e3). One service for both lanes (contract on the board):
--   A.Voice{ family, cat, speaker = { token, name, role, faction }, facts = { ... }, brief, plain = { title, body }, record,
--            sink = "comms", priority, key, sender, cmdid, deliver = function(title, body, voiced) }
-- Every call goes through the request governor under its category (LlmAllow + SendDirect, as #877's CORPS voices do). A refused call,
-- a failed or unusable reply, a timeout, or the PLAIN setting delivers the plain message at once - no event is ever lost.
-- The reply is checked in code before it is shown: every number it holds must be in the facts, no more than one name it does not know,
-- no machine words. The plain record line travels under a voiced message (ledger VOICE-RECORD; the default until Ken rules).
-- PURE parts (VoiceWanted, VoicePrompt, VoiceParse, VoiceCheck) are driven by voicegate with the floor model's real failure shapes.
-- ASCII only in every literal (Zekton).

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][SAY] " .. tostring(m)) end end
local function s(v) if v == nil then return "" end return tostring(v) end
local function rnow() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end

-- SETTINGS > OTHER > MESSAGES (aic_tune keys o_voice / o_voiceRecord)
A.VOICE = A.VOICE or {}
if A.VOICE.mode == nil then A.VOICE.mode = 2 end         -- 2 EVERY MESSAGE / 1 PEOPLE AND REPORTS / 0 PLAIN (no calls)
if A.VOICE.record == nil then A.VOICE.record = true end  -- the plain record line under a voiced message
if A.VOICE.routine == nil then A.VOICE.routine = 1 end   -- o_voiceRoutine: 1 FOLDED INTO SITREPS / 0 EACH ON ITS OWN (Codex's aic_sa SaRoutineMode reads the key)
local K = { wait = 90, maxPending = 6, keyWindow = 600, maxTokens = 900 }   -- real seconds before the plain line goes instead
A.VOICE_K = K

-- the families: tier "person" (someone writes to you about something that matters to them), "report" (an officer reports to you),
-- "routine" (a notice). cat = the governor category its calls are counted under.
A.VOICE_FAMILY = A.VOICE_FAMILY or {}
local FAM = A.VOICE_FAMILY
FAM.found_out = FAM.found_out or { tier = "person", cat = "diplomacy" }
FAM.petition = FAM.petition or { tier = "person", cat = "councils" }
FAM.school = FAM.school or { tier = "report", cat = "careers" }
FAM.briefing = FAM.briefing or { tier = "person", cat = "conv" }
FAM.rumour = FAM.rumour or { tier = "person", cat = "diplomacy" }
FAM.demand = FAM.demand or { tier = "person", cat = "councils" }
FAM.story = FAM.story or { tier = "person", cat = "councils" }
FAM.personnel = FAM.personnel or { tier = "report", cat = "careers" }
FAM.supply = FAM.supply or { tier = "person", cat = "conv" }   -- CLAUDE 545 THE CONTRACT'S END (aic_supply.lua): a station manager about your contract
FAM.proclamation = FAM.proclamation or { tier = "person", cat = "news" }   -- NEWSPOP (aic_proclaim.lua): a ruler to the galaxy

-- pure: does this family get a voice at this mode? (unknown families count as routine)
function A.VoiceWanted(family, mode)
    mode = tonumber(mode) or 2
    if mode <= 0 then return false end
    local tier = (FAM[s(family)] or {}).tier or "routine"
    if mode == 1 then return tier == "person" or tier == "report" end
    return true
end

-- pure: how the speaker stands with the commander, in words (card.trust 0..100; nil = not known)
local function trustWords(t)
    t = tonumber(t)
    if not t then return nil end
    if t >= 70 then return "you trust the commander" end
    if t >= 45 then return "you are on fair terms with the commander" end
    if t >= 25 then return "you are wary of the commander" end
    return "you do not trust the commander"
end

-- pure: a pronoun line for each officer of the corps the facts name (the engine's isfemale, from the corps census), at most 4 -
-- live #1107b388: the model called Dala Mi "she" from her name alone. officers = A._corpsOfficersAll or A._corpsOfficers.
function A.VoicePronouns(facts, officers, speaker)
    local text = table.concat(type(facts) == "table" and facts or {}, " ")
    local out, seen = {}, {}
    for _, o in ipairs(type(officers) == "table" and officers or {}) do
        local nm = type(o) == "table" and s(o.name) or ""
        if nm ~= "" and #nm >= 3 and not seen[nm] and o.female ~= nil and text:find(nm, 1, true)
            and not (type(speaker) == "table" and s(speaker.name) == nm) then
            seen[nm] = true
            out[#out + 1] = nm .. ((o.female == true) and " is a woman (she, her)." or " is a man (he, him).")
            if #out >= 4 then break end
        end
    end
    return out
end

-- pure: the prompt. card = the speaker's card (persona, trust, dnd) or nil
function A.VoicePrompt(msg, card)
    msg = type(msg) == "table" and msg or {}
    local sp = type(msg.speaker) == "table" and msg.speaker or {}
    local who = s(sp.name ~= nil and sp.name or "someone")
    local role = s(sp.role)
    local lines = {}
    lines[#lines + 1] = "You are " .. who .. ((role ~= "") and (", " .. role) or "") .. ((s(sp.faction) ~= "") and (", of " .. s(sp.faction)) or "")
        .. ", in the X4 galaxy. " .. ((s(msg.audience) ~= "") and s(msg.audience) or "You are writing a message to the commander (the person you answer to or deal with).")
    if type(card) == "table" then
        if s(card.persona) ~= "" then lines[#lines + 1] = "Your manner: " .. s(card.persona) .. "." end
        if sp.officer and A.CommandTemperament then local ok, t = pcall(A.CommandTemperament, card); if ok and s(t) ~= "" then lines[#lines + 1] = (s(t):gsub("^%s+", "")) end end
        local tw = trustWords(card.trust)
        -- 645 (live 643: a first-days letter from an Admiral who "does not trust the commander" belittled each thing a new player
        -- did): a message may leave the standing out (msg.standing == false); every other family is unchanged
        if tw and msg.standing ~= false then lines[#lines + 1] = "How you stand: " .. tw .. "." end
    end
    -- NEWSPOP: a speaker with no card of their own (a realm's head) brings their manner with them
    if s(msg.manner) ~= "" and not (type(card) == "table" and s(card.persona) ~= "") then lines[#lines + 1] = "Your manner: " .. (s(msg.manner):gsub("%.%s*$", "")) .. "." end
    if s(msg.brief) ~= "" then lines[#lines + 1] = "WHAT THIS MEANS TO YOU: " .. s(msg.brief) end
    lines[#lines + 1] = "WHAT HAPPENED (the only facts you may use - do not add any, and do not change a name or a number):"
    for i, f in ipairs(type(msg.facts) == "table" and msg.facts or {}) do lines[#lines + 1] = i .. ". " .. s(f) end
    -- live #1107b412: as a numbered fact the pronoun note was reported ("He is a man, and his record reflects that")
    if type(msg.pronouns) == "table" and #msg.pronouns > 0 then
        lines[#lines + 1] = "HOW TO REFER TO THEM (for your grammar only - never say this in your message): " .. table.concat(msg.pronouns, " ")
    end
    lines[#lines + 1] = "Write it as yourself: with feeling and opinion, in your own manner - it may be angry, wry, cold, proud, hurt or"
        .. " warm, whatever this person would be. Plain words. Do not explain the game, do not mention facts, records or instructions,"
        .. " no stage directions."
    lines[#lines + 1] = 'Answer ONLY with JSON: {"subject": "<the subject line, in your words, at most 8 words>",'
        .. ' "message": "<your message, ' .. ((s(msg.length) ~= "") and s(msg.length) or "2 to 4 sentences") .. '>"}'
    return table.concat(lines, "\n")
end

-- pure: ASCII, no quotes around it, no markdown, trimmed
local function clean(t, maxLen)
    t = s(t):gsub("\r", " "):gsub("\n+", " ")
    -- CLAUDE (Codex paused) 590 (live 589: "a fifteenminute patrol"): the baseline model writes U+2010/U+2011 hyphens and narrow or
    -- no-break spaces; they are a hyphen and a space, not nothing
    t = t:gsub("\226\128[\144\145]", "-"):gsub("\226\128[\137\138\175]", " "):gsub("\194\160", " ")
    t = t:gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"'):gsub("\226\128[\147\148]", "-"):gsub("\226\128\166", "..."):gsub("[\128-\255]", "")
    t = t:gsub("%*%*", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1"):gsub("%s+", " ")
    if maxLen and #t > maxLen then
        local cut = t:sub(1, maxLen)
        t = cut:match("^(.*[%.!%?])") or (cut:gsub("%s+%S*$", "") .. "...")
    end
    return t
end

-- live #1107b385: "the facts" is how people talk ("I want the facts of your past"); only phrases that betray the instructions are refused
-- CLAUDE (Codex paused) 595 (live #1110b594, measured: 3 of 5 refusals were the bare word "prompt", 1 "instruction" - "prompt
-- delivery", "I await your instructions"): those two are how people talk too; only the phrases that betray the briefing are refused
local MACHINE = { "json", "fact sheet", "facts provided", "facts given", "given facts", "provided facts", "language model", "as an ai",
                  "system prompt", "in the prompt", "prompt above", "prompt says", "prompt told", "prompt asked", "my prompt", "this prompt",
                  "instructions above", "instructions given to me", "as instructed above", "the record says",
                  "commander (the person", "what this means to you", "<", ">" }
local KNOWN_CAPS = { I = true, The = true, A = true, An = true, And = true, But = true, Commander = true, Admiral = true, Captain = true,
                     Commodore = true, Lieutenant = true, Sergeant = true, Corporal = true, Sir = true, Ma = true, We = true, You = true,
                     My = true, Our = true, Your = true, It = true, This = true, That = true, If = true, When = true, Now = true, So = true,
                     No = true, Yes = true, Do = true, Know = true, Let = true, Next = true, Tell = true, Be = true }

-- pure: does the text hold only what the facts hold? -> true | false, why
function A.VoiceCheck(text, msg, noNames)
    local low = s(text):lower()
    for _, w in ipairs(MACHINE) do if low:find(w, 1, true) then return false, "machine words (" .. w .. ")" end end
    if type(msg.pronouns) == "table" and #msg.pronouns > 0 then   -- live #1107b412: the grammar note said aloud
        for _, w in ipairs({ " is a man", " is a woman", "he, him", "she, her" }) do
            if low:find(w, 1, true) then return false, "said the pronoun note aloud (" .. w .. ")" end
        end
    end
    local sp = type(msg.speaker) == "table" and msg.speaker or {}
    local known = (table.concat(type(msg.facts) == "table" and msg.facts or {}, " ") .. " " .. s(msg.brief) .. " " .. s(sp.name) .. " "
        .. s(sp.role) .. " " .. s(sp.faction) .. " " .. s(msg.plain and msg.plain.title) .. " " .. s(msg.record))
    -- 595 (live 594: "18,471" refused when the facts said 18471): a thousands separator is not a new number, either way round
    local knownPlain = known:gsub("(%d),(%f[%d])", "%1")
    for num in s(text):gmatch("%d[%d,%.]*") do
        local n = num:gsub("[,%.]+$", "")
        if not known:find(n, 1, true) and not knownPlain:find((n:gsub(",", "")), 1, true) then
            return false, "a number not in the facts (" .. n .. ")"
        end
    end
    local strange = {}
    local knownLow = known:lower()   -- live #1107b384: "Fleet School" when the facts say "fleet school" is not a new name
    local t = " " .. s(text)
    for pos, word in t:gmatch("()(%u%l%l+)") do   -- mid-sentence capitals only (a sentence's first word is not a name)
        local before = t:sub(1, pos - 1):match("(%S)%s*$")
        if before and not before:match("[%.!%?\"']") and not KNOWN_CAPS[word] and not knownLow:find(word:lower(), 1, true) then strange[#strange + 1] = word end
    end
    if not noNames and #strange >= 2 then return false, "names not in the facts (" .. table.concat(strange, ", ") .. ")" end
    return true
end

-- pure: one usable {subject, message} from the reply, or nil and why
function A.VoiceParse(raw, msg)
    msg = type(msg) == "table" and msg or {}
    local o
    if type(raw) == "string" and raw ~= "" and (A.DecodeJsonLoose or A.DecodeJsonObject) then
        local ok, v = pcall(function() return (A.DecodeJsonLoose and A.DecodeJsonLoose(raw)) or (A.DecodeJsonObject and A.DecodeJsonObject(raw)) end)
        if ok and type(v) == "table" then o = v end
    end
    -- 649: a message may read a choice the speaker made inside its bounds (an errand's hours); the caller clamps it
    -- (o is nil when the reply was not whole JSON; the caller may then read its field from the raw text)
    if type(msg.onObject) == "function" then pcall(msg.onObject, o, raw) end
    local subject = o and o.subject or (type(raw) == "string" and raw:match('"subject"%s*:%s*"(.-)"')) or nil
    local message = o and o.message or (type(raw) == "string" and raw:match('"message"%s*:%s*"(.-)"%s*}?%s*$')) or nil
    if type(message) ~= "string" then return nil, "no message" end
    subject, message = clean(subject, 70), clean(message, tonumber(msg.maxLen) or 700)
    if #message < 20 then return nil, "message too short" end
    for _, m in ipairs(type(msg.must) == "table" and msg.must or {}) do
        if not message:find(m, 1, true) then return nil, "dropped " .. m end
    end
    local lowm = message:lower()
    for _, w in ipairs(type(msg.forbid) == "table" and msg.forbid or {}) do
        if lowm:find(w, 1, true) then return nil, "said what it may not (" .. w .. ")" end
    end
    if subject == "" then subject = clean(msg.plain and msg.plain.title, 70) end
    -- live #1107b384: a subject in Title Case ("Recent Exam Outcome") is style - its words are not read as names; its numbers are
    local ok, why = A.VoiceCheck(subject, msg, true)
    if ok then ok, why = A.VoiceCheck(message, msg) end
    if not ok then return nil, why end
    return { subject = subject, message = message }
end

-- who speaks for a realm to the commander: its representative (HubFactions), else its council
function A.VoiceRealmSpeaker(fac, facName)
    local name = s(facName ~= nil and facName or ((A.FactionName and A.FactionName(fac)) or fac))
    local rep
    local ok, list = pcall(function() return A.HubFactions and A.HubFactions() or {} end)
    for _, f in ipairs(ok and type(list) == "table" and list or {}) do
        if type(f) == "table" and ((f.id ~= nil and s(f.id) == s(fac)) or s(f.name) == name) then rep = f.rep; break end
    end
    return { name = (s(rep) ~= "") and s(rep) or ("The council of " .. name), role = "who speaks for " .. name .. " to the commander", faction = name }
end
-- the corps' senior serving officer (the commander's second-in-command), else nil
function A.VoiceSeniorOfficer()
    local ok, off = pcall(function() return A.SetupFirstOfficer and A.SetupFirstOfficer(A._corps) end)
    if ok and type(off) == "table" and s(off.name) ~= "" then
        return { token = off.token, name = off.name, role = s(off.title) .. " (" .. s(off.post) .. "), the commander's second-in-command", officer = true }
    end
    return nil
end

-- a personnel notice in the voice of the commander's second-in-command (the corps' senior serving officer), from the plain message's
-- own sentences; false when nobody is seated (the caller sends its plain line). brief: what it means to them.
function A.VoicePersonnel(title, body, pri, cmdid, brief, key, plainSender)
    local sp = A.Voice and A.VoiceSeniorOfficer and A.VoiceSeniorOfficer()
    if not sp then return false end
    return A.Voice({ family = "personnel", speaker = sp, facts = A.VoiceFacts(body), brief = brief or A.VoicePersonnelBrief(title),
        plain = { title = title, body = body, sender = plainSender or "Fleet Personnel" }, record = body, sender = sp.name, priority = pri or "normal",
        cmdid = cmdid or "", key = key }) == true
end
-- a message in a named person's voice (the board's president, the officer who searched, ...), from the plain message's own sentences;
-- false when the service is not there (the caller sends its plain line)
function A.VoiceFrom(speaker, title, body, pri, cmdid, brief, plainSender, family)
    if not (A.Voice and type(speaker) == "table" and s(speaker.name) ~= "") then return false end
    return A.Voice({ family = family or "personnel", speaker = speaker, facts = A.VoiceFacts(body), brief = brief or A.VoicePersonnelBrief(title),
        plain = { title = title, body = body, sender = plainSender or speaker.name }, record = body, sender = speaker.name,
        priority = pri or "normal", cmdid = cmdid or "" }) == true
end

-- what a personnel notice means to the one telling it, by its kind
function A.VoicePersonnelBrief(title)
    local t = s(title):upper()
    if t:find("^FALLEN") then return "One of the commander's officers has fallen, and you are the one who has to tell the commander." end
    if t:find("^ADRIFT") then return "One of the commander's officers is alive in a space suit after losing their ship, and time is short." end
    if t:find("^MISSING") then return "One of the commander's officers is missing, and nobody knows where they are." end
    if t:find("^RECOVERED") then return "One of the commander's officers who was lost has been brought back alive." end
    if t:find("^POST VACATED") then return "A missing officer's post has been passed on under the regulations, and you are telling the commander." end
    if t:find("^WHEREABOUTS") then return "The commander asked where one of their officers is, and you are answering." end
    if t:find("^SERVICE NOTE") then return "Two of the commander's officers have become mentor and protege, and you are noting it for the commander." end
    if t:find("^SUCCESSION") then return "A post changed hands after its officer was lost or relieved, and you are telling the commander who holds it now." end
    if t:find("^ESTABLISHMENT") then return "The fleet has grown enough for a larger establishment - new posts are open in the corps." end
    if t:find("^HONOURS") then return "Officers of the commander's fleet have earned decorations, and you are telling the commander who and why." end
    if t:find("^RIVAL DOWN") then return "An enemy officer the fleet kept meeting has gone down with his ship." end
    if t:find("^RIVAL") then return "An enemy officer keeps turning up against the fleet - a name to remember." end
    if t:find("^VETERAN") or t:find("^VET") then return "One of the commander's ships has earned its standing through what it has been through." end
    if t:find("^FILE CLOSED") then return "An agent on the commander's security file has vanished from the organisation; the file is closed." end
    if t:find("^AGENT EXPOSED") then return "An enemy agent has been exposed inside the commander's organisation." end
    if t:find("^BOARD OF INQUIRY") then return "Your board of inquiry has reached its finding on an officer, and you are giving it to the commander." end
    if t:find("^INCIDENT") then return "One of the commander's ships fired on a friend, and nothing on record says why." end
    return "You are telling the commander about one of their officers."
end

-- pure: a plain message's sentences, as numbered facts (the voice may use these and nothing else)
function A.VoiceFacts(body)
    local out = {}
    for sent in (s(body):gsub("\n", " ") .. " "):gmatch("(.-[%.!%?][\"']?)%s+") do
        sent = sent:gsub("^%s+", "")
        if sent ~= "" then out[#out + 1] = sent end
    end
    if #out == 0 and s(body) ~= "" then out[1] = s(body) end
    return out
end

-- ---------------------------------------------------------------- live
A._voice = A._voice or { pending = {}, sent = {}, n = 0, voiced = 0, plain = 0 }
local V = A._voice

local function deliver(msg, title, body, voiced)
    local text = s(body)
    if voiced and A.VOICE.record ~= false and s(msg.record) ~= "" then text = text .. "\n\nOn record: " .. s(msg.record) end
    if voiced then V.voiced = V.voiced + 1 else V.plain = V.plain + 1 end
    -- 666 ONBOARD-LETTER-1: a sender that asks is told the words that go out, voiced or plain (the first-days letter is
    -- shown on GETTING STARTED); it changes nothing about the delivery
    if type(msg.onText) == "function" then pcall(msg.onText, s(title), text, voiced and true or false) end
    if type(msg.deliver) == "function" then
        local ok, e = pcall(msg.deliver, title, text, voiced)
        if not ok then log("deliver failed for " .. s(msg.family) .. ": " .. s(e)) end
        return
    end
    if AddUITriggeredEvent then
        local ev = { title = s(title), sender = s((not voiced and msg.plain and msg.plain.sender) or msg.sender), priority = msg.priority or "normal", cmdid = s(msg.cmdid), body = text }
        for k, v in pairs(type(msg.event) == "table" and msg.event or {}) do if ev[k] == nil then ev[k] = v end end
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", ev) end)
    end
end

local function plainNow(msg, why)
    log("PLAIN " .. s(msg.family) .. " (" .. s(why) .. "): " .. s(msg.plain and msg.plain.title))
    deliver(msg, msg.plain and msg.plain.title or "", msg.plain and msg.plain.body or "", false)
end

-- the service. Returns true when the message is on its way (voiced or plain).
function A.Voice(msg)
    if type(msg) ~= "table" or type(msg.plain) ~= "table" then return false end
    local key = s(msg.key ~= nil and msg.key or (s(msg.family) .. "|" .. s(msg.plain.title) .. "|" .. s(msg.plain.body)))
    local t = rnow()
    if V.sent[key] and t - V.sent[key] < K.keyWindow then log("REPEAT " .. key .. " - not sent again"); return true end
    V.sent[key] = t
    local fam = FAM[s(msg.family)] or {}
    if not A.VoiceWanted(msg.family, A.VOICE.mode) then return plainNow(msg, "messages set plain for " .. s(fam.tier or "routine")) or true end
    if not A.SendDirect then return plainNow(msg, "no service") or true end
    local n = 0
    for _ in pairs(V.pending) do n = n + 1 end
    if n >= K.maxPending then return plainNow(msg, "too many waiting") or true end
    -- every voice is counted under the governor's "voices" category (llmbudgetgate pins a literal category at each site)
    local maxTok = tonumber(msg.max_tokens) or K.maxTokens   -- NEWSPOP: a proclamation has room (Ken: 'stop caring about token limits')
    local ticket = A.LlmAllow and A.LlmAllow("voices", { what = "voice " .. s(msg.family), max_tokens = maxTok }) or {}
    if ticket.held then return plainNow(msg, "thinking allowance held") or true end
    if type(msg.facts) == "table" and A.VoicePronouns then
        local pro = A.VoicePronouns(msg.facts, A._corpsOfficersAll or A._corpsOfficers, msg.speaker)
        if #pro > 0 then msg.pronouns = pro end   -- beside the facts, never among them (VoicePrompt)
    end
    V.n = V.n + 1
    local id = V.n
    local p = { msg = msg, at = t, done = false }
    V.pending[id] = p
    local function go(card, refused)
        local prompt = A.VoicePrompt(msg, type(card) == "table" and card or nil)
        if refused then   -- 488: the second try is told exactly why the first was refused (the first prompt is unchanged)
            prompt = prompt .. "\n\nYOUR LAST DRAFT WAS REFUSED: " .. refused .. ". Write it again. Use only the numbers, names and places the facts give."
        end
        local ok = pcall(A.SendDirect, { { role = "system", content = prompt } },
            { bg = true, max_tokens = maxTok, response_format = { type = "json_object" }, cat = "voices", ticket = ticket },
            function(okR, reply, _, errText)
                if p.done then return end   -- the plain line already went (timeout)
                if A.LlmHeld and A.LlmHeld(errText) then p.done, V.pending[id] = true, nil; return plainNow(msg, "held: " .. s(errText)) end
                local r, why = nil, s(errText)
                if okR then r, why = A.VoiceParse(reply, msg) end
                -- 488 (live #1109b485: C-620's proclamation went plain on 'a number not in the facts (4)'): a reply the checks refuse gets ONE
                -- more governed try, told exactly why; a second refusal, a held allowance or the timeout delivers the plain line as before
                if not r and okR and not p.retried and not msg.singleAttempt then
                    p.retried = true
                    local t2 = A.LlmAllow and A.LlmAllow("voices", { what = "voice " .. s(msg.family) .. " (again)", max_tokens = maxTok }) or {}
                    if not t2.held then
                        ticket = t2
                        log("AGAIN " .. s(msg.family) .. " - the first reply was refused: " .. s(why))
                        return go(card, s(why))
                    end
                end
                p.done, V.pending[id] = true, nil
                if not r then return plainNow(msg, "unusable reply: " .. s(why)) end
                log("VOICED " .. s(msg.family) .. " by " .. s(msg.speaker and msg.speaker.name) .. ": " .. r.subject .. " | " .. r.message:sub(1, 160))
                deliver(msg, r.subject, r.message, true)
            end)
        if not ok then
            p.done, V.pending[id] = true, nil
            if A.LlmRelease then A.LlmRelease(ticket) end
            plainNow(msg, "the call could not start")
        end
    end
    local tk = msg.speaker and msg.speaker.token
    if tk and tk ~= "" and A.WithCard then
        local okW = pcall(A.WithCard, tk, function(card) go(card) end)
        if not okW then go(nil) end
    else
        go(nil)
    end
    return true
end

-- the poll (MD's 1 s AIChat.poll): a voice that does not come in time is replaced by the plain line; late replies are dropped
function A.VoicePoll()
    local t = rnow()
    for id, p in pairs(V.pending) do
        local wait = tonumber(p.msg.wait) or K.wait
        if not p.done and t - p.at > wait then
            p.done, V.pending[id] = true, nil
            plainNow(p.msg, "no reply in " .. wait .. " s")
        end
    end
end
if RegisterEvent then pcall(RegisterEvent, "AIChat.poll", function() A.VoicePoll() end) end


-- ---------------------------------------------------------------- the MD bridge (VOICE contract, Lua half - Codex wires the MD half)
-- MD raises AIChat.voice with one wire string: key|family|sink|priority|seed|name|role|faction|title|body  (body last: it may hold '|').
-- seed = the speaker's NPC seed ("" for none: the second-in-command speaks). sink: "comms" -> the inbox. "toast" / "logbook" are meant
-- to go back to MD on a voice_ready event for its cue to show or write - but the Forge refuses a Lua event with no MD listener
-- (lua_md.missing_listener, batch 389), so until Codex's MD half adds that listener every sink is delivered to the inbox. PLAIN, a
-- refused or failed call or a timeout deliver the plain words, so a key is always answered.
function A.VoiceWire(wire)
    local f = {}
    local rest = s(wire)
    for _ = 1, 9 do
        local a, b = rest:match("^([^|]*)|(.*)$")
        if not a then return nil end
        f[#f + 1] = a
        rest = b
    end
    f[10] = rest
    local m = { key = f[1], family = (f[2] ~= "") and f[2] or "md", sink = (f[3] ~= "") and f[3] or "comms", priority = (f[4] ~= "") and f[4] or "normal",
                seed = f[5], name = f[6], role = f[7], faction = f[8], title = f[9], body = f[10] }
    if m.key == "" or m.title == "" or m.body == "" then return nil end
    return m
end
function A.VoiceFromMd(wire)
    local m = A.VoiceWire(wire)
    if not m then log("MD wire unreadable: " .. s(wire):sub(1, 120)); return false end
    local sp
    if m.seed ~= "" and m.name ~= "" then
        sp = { token = "npc" .. m.seed:gsub("^%-", "m"), name = m.name, role = (m.role ~= "") and m.role or nil, faction = (m.faction ~= "") and m.faction or nil }
    elseif m.name ~= "" then
        sp = { name = m.name, role = (m.role ~= "") and m.role or nil, faction = (m.faction ~= "") and m.faction or nil }
    else
        sp = A.VoiceSeniorOfficer and A.VoiceSeniorOfficer()
    end
    if not (A.Voice and sp) then
        if AddUITriggeredEvent then
            pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = m.title, body = m.body, sender = (m.name ~= "") and m.name or "Fleet Command",
                priority = m.priority, cmdid = "" }) end)
        end
        return true
    end
    local msg = { family = m.family, speaker = sp, facts = A.VoiceFacts(m.body), brief = A.VoicePersonnelBrief(m.title),
        plain = { title = m.title, body = m.body, sender = (m.name ~= "") and m.name or "Fleet Command" }, record = m.body,
        sender = sp.name, priority = m.priority, key = "md|" .. m.key }
    return A.Voice(msg)   -- every sink to the inbox until the MD listener for voice_ready exists
end
if RegisterEvent then pcall(RegisterEvent, "AIChat.voice", function(_, param) pcall(A.VoiceFromMd, param) end) end

if DebugError then DebugError("[AICHAT][SAY] aic_voice.lua loaded") end
