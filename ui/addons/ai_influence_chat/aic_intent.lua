-- aic_intent.lua - INTENT-1 (Ken 2026-11-06): BALDUR'S GATE STYLE ATTEMPT BUTTONS beside the comm input.
-- Ken: "add a setting for Baldur's Gate style buttons beside the input ... bribe, give, threaten, persuade ... so that people can
-- play how they want." A pressed button says outright what the NEXT line is: the dice roll exactly that attempt, whatever the words
-- (and whatever the reply's own declaration). GIVE makes the line a gift (it must name a sum) - a gift is never a roll.
-- SETTINGS > SOCIAL > CONVERSATION "Attempt buttons beside the input" SHOWN* (press one, or just talk: the words are read as before)
-- / HIDDEN (the words alone) / ONLY THE BUTTONS (words alone never roll - only a pressed button makes a line an attempt).
-- Hooks: aic_phrase AttemptRead's end (DeclaredIntentApply) and DndGroundTurn's start (AttemptDeclaredOut) - two marked CLAUDE
-- INTENT-1 lines; aic_menu onInput stamps the line (AttemptStamp); the plate and EXPAND draw the row (AttemptButtonsRow).
-- STAGE C (Ken 2026-11-06: "let's move to the LLM understanding the intent, and that is what determines the dice rolls ... if it
-- seems vague, then just ask for clarity"): before the reply, one short call reads what the commander is ATTEMPTING with his line
-- (aic_menu onInput waits for it). Its reading decides the dice exactly as a button does; "unclear" makes the NPC ask what he means
-- (once - a second dodge takes the more suspicious reading); a failed reading falls back to the words (aic_phrase, unchanged).
-- Measured first (spec INTENT-1, Stage A): the words 55/95, the reading 83/95 on gpt-oss-120b. Code keeps the money and the dice.
-- SETTINGS > SOCIAL > CONVERSATION "Who reads what you attempt" THE LISTENER* / THE WORDS; "When they can't tell what you mean"
-- THEY ASK* / THEY GUESS. Gate: tools/intentgate_test.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][INTENT] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function trim(x) return (s(x):gsub("^%s+", ""):gsub("%s+$", "")) end

A.INTENT = A.INTENT or {}
if A.INTENT.buttons == nil then A.INTENT.buttons = 1 end   -- 1 SHOWN* / 0 HIDDEN / 2 ONLY THE BUTTONS
A.INTENT_LABEL = { persuade = "PERSUADE", bribe = "BRIBE", threaten = "THREATEN", deceive = "DECEIVE", gift = "GIVE", poach = "POACH" }
A.ATTEMPT_KIND = A.ATTEMPT_KIND or {}
A.ATTEMPT_KIND.undeclared = "said without an attempt button (only a pressed button makes a line an attempt)"

-- which buttons this correspondent offers -> list of ids, or nil (HIDDEN / no conversation)
function A.AttemptButtonsFor(ctx)
    local mode = tonumber(A.INTENT.buttons) or 1
    if mode == 0 or type(ctx) ~= "table" then return nil end
    local fac = s(ctx.real_facid)
    local own = s(ctx.npc_owned) == "1" or fac == "player"
    if own then return { "persuade", "threaten", "deceive" } end   -- his own people: no bribes, no gifts, no poaching his own
    local ids = { "persuade", "bribe", "threaten", "deceive" }
    if A.PATRON and A.PATRON.gifts ~= false and fac ~= "" and fac ~= "xenon" and fac ~= "khaak" then ids[#ids + 1] = "gift" end
    ids[#ids + 1] = "poach"
    return ids
end
-- a press arms the NEXT line (a second press of the same button disarms it)
function A.AttemptPress(id)
    if not A.INTENT_LABEL[s(id)] then return nil end
    A._attemptSel = (A._attemptSel ~= id) and id or nil
    log("button " .. s(id) .. (A._attemptSel and " armed for the next line" or " released"))
    return A._attemptSel
end
-- the line is sent (aic_menu onInput): the armed button rides THIS line, once
function A.AttemptStamp(text)
    A._attemptLine = A._attemptSel and { text = trim(text), intent = A._attemptSel } or nil
    if A._attemptLine then log("the line is declared " .. A._attemptLine.intent .. ": " .. A._attemptLine.text:sub(1, 80)) end
    A._attemptSel = nil
    A._attemptOpen = nil   -- CLAUDE SIMPLE-UI-1 P2: SIMPLIFIED folds the attempts again after each line
    return A._attemptLine
end
-- the declared attempt of this exact line -> intent, "button" | "reader" (a pressed button first, then the listener's reading), or nil
function A.DeclaredFor(text)
    local t = trim(text)
    local d = A._attemptLine
    if type(d) == "table" and (tonumber(A.INTENT.buttons) or 1) ~= 0 and d.text == t then return d.intent, "button" end
    local r = A._intentLine
    if type(r) == "table" and r.text == t and r.dice then return r.dice, "reader" end
    return nil
end
-- aic_phrase AttemptRead's end (CLAUDE INTENT-1 hook): a declared attempt is the only one shown and permitted; ONLY THE BUTTONS
-- withholds the dice from an undeclared line
function A.DeclaredIntentApply(att)
    if type(att) ~= "table" then return att end
    local mode = tonumber(A.INTENT.buttons) or 1
    local d, by = A.DeclaredFor(att.text)
    if d == "gift" then att.declaredGift = true; return att end   -- a gift is no roll: the gift reads the line (GiftFromLine)
    if d then
        att.non, att.declared, att.declaredBy = nil, d, by
        att.show = { [d] = true }
        att.cues = type(att.cues) == "table" and att.cues or {}
        att.cues.permit = type(att.cues.permit) == "table" and att.cues.permit or {}
        att.cues[d] = att.cues[d] or ("declared by the commander: " .. d)
        att.cues.permit[d] = att.cues.permit[d] or att.text
        return att
    end
    -- the listener read no attempt: ordinary talk is no roll (a loan asked of a lender keeps its own roll); unclear: they ask
    local r = A._intentLine
    if type(r) == "table" and r.text == trim(att.text) and not att.non then
        if r.unclear and r.vague then
            A.ATTEMPT_KIND.unclear = (r.readings and r.readings[1] or "pressure") .. " that never says what he wants of you."
                .. " Do not guess and do not give or promise him anything: ask him plainly, in your own words and manner, what he wants"
            att.non, att.show = "unclear", {}
        elseif r.unclear then
            A.ATTEMPT_KIND.unclear = "unclear to you - it could be " .. table.concat(r.readings or {}, " or ")
                .. ". Do not guess and do not give him what he may be after: ask him plainly, in your own words and manner, what he means"
            att.non, att.show = "unclear", {}
        elseif r.plain and not (type(att.cues) == "table" and att.cues.loan) then
            att.non, att.show = "plain", {}
        end
    end
    if mode == 2 and not att.non then att.non, att.show = "undeclared", {} end
    return att
end
-- aic_phrase DndGroundTurn's start (CLAUDE INTENT-1 hook): the pressed button IS the attempt, whatever the reply declared
function A.AttemptDeclaredOut(att, ci)
    if type(att) ~= "table" or not att.declared then return nil end
    log("DND " .. att.declared .. " check DECLARED by " .. ((att.declaredBy == "reader") and "the listener's reading" or "the commander's button")
        .. ((s(ci) ~= "" and ci ~= att.declared) and (" (the reply said " .. s(ci) .. ")") or ""))
    return att.declared
end
-- the row of buttons (the plate in aic_menu, EXPAND in aic_comm): a 12-column table, two columns a button
function A.AttemptButtonsRow(ct, ctx, after, fs)
    local ids = A.AttemptButtonsFor(ctx)
    if not ids or #ids == 0 or type(ct) ~= "table" then return nil end
    -- CLAUDE SIMPLE-UI-1 P2: SIMPLIFIED folds the attempts behind one button until it is pressed; an armed attempt stays shown,
    -- and the row folds again once the line is sent (AttemptStamp). Same buttons, same AttemptPress as CLASSIC once open.
    if A.SimpleUIOn and A.SimpleUIOn() and not A._attemptOpen and not A._attemptSel then
        -- live 860: 4 columns cut the label off ("PERSUADE, PRESS O..."); 8 columns, and your own people get no BARGAIN (no bribes)
        local bargain = false
        for _, id in ipairs(ids) do if id == "bribe" or id == "gift" or id == "poach" then bargain = true end end
        local frow = ct:addRow(true, {})
        frow[1]:setColSpan(8)
        frow[1]:createButton({ active = true }):setText(bargain and "PERSUADE, PRESS, BARGAIN" or "PERSUADE OR PRESS", { halign = "center", fontsize = fs })
        frow[1].handlers.onClick = function() A._attemptOpen = true; log("attempts unfolded"); if after then pcall(after, nil) end end
        return frow
    end
    local row = ct:addRow(true, {})
    for i, id in ipairs(ids) do
        local cell = row[(i - 1) * 2 + 1]
        cell:setColSpan(2)
        local on = (A._attemptSel == id)
        cell:createButton({ active = true }):setText(on and ("[ " .. A.INTENT_LABEL[id] .. " ]") or A.INTENT_LABEL[id],
            { halign = "center", fontsize = fs, color = on and Color and Color["text_warning"] or nil })
        cell.handlers.onClick = function() A.AttemptPress(id); if after then pcall(after, id) end end
    end
    return row
end

-- ================================================================ STAGE C: THE LISTENER READS WHAT HE IS ATTEMPTING
if A.INTENT.reader == nil then A.INTENT.reader = 1 end     -- "Who reads what you attempt" 1 THE LISTENER* / 0 THE WORDS
if A.INTENT.clarify == nil then A.INTENT.clarify = 1 end   -- "When they can't tell what you mean" 1 THEY ASK* / 0 THEY GUESS
A.INTENT_K = { turns = 6, maxTok = 800 }   -- live #1109b520: 260 cut 2 of 5 readings (reply_tok=260) - the floor model reasons first
if A.INTENT.claimMerit == nil then A.INTENT.claimMerit = 1 end   -- 491 "What the record backs is believed" 1 YES* / 0 NO
-- 619 CLAIM-DICE-1 (Ken 2026-11-12, approved A; live 2026-11-13): "What you tell your own officers" 1 IS DIRECTION* (no roll: the
-- Commander telling his own officer how things stand is not an attempt to sway them) / 0 IS WEIGHED (rolled like anyone's claim).
-- The DECEIVE button always rolls; other realms' people always weigh a claim.
if A.INTENT.ownClaims == nil then A.INTENT.ownClaims = 1 end
A.CLAIM_K = { merit = 75, maxAge = 172800 }   -- 491: merit on the deceive check for a claim the councils' book backs (48 game hours); 492 live: +50 left true news at 55% after an earlier failed lie - now +75 (the 95 clamp holds)
-- 491 CLAIM MERIT (live #1109b485 and #1109b490: true questions naming public news rolled Deceive 35% / 23%, the second FAILED).
-- Ken's rule - dice are the backstop: the roll stays; a claim the public record backs earns bounded merit, a lie earns nothing.
local CLAIM_WORDS = { declare_war = { "war" }, refuse_peace = { "war", "refus" }, seek_peace = { "peace" }, accept_peace = { "peace" },
    surrender = { "surrender", "peace" }, ultimatum = { "ultimatum" }, denounce = { "denounc" }, demand_reparations = { "reparation" },
    offer_alliance = { "allian", "allied" }, accept_alliance = { "allian", "allied" }, break_alliance = { "allian" },
    warn_sanction = { "sanction" }, impose_sanction = { "sanction" }, lift_sanction = { "sanction" } }
local STOP = { the = true, ["of"] = true, ["and"] = true, company = true, free = true }
local function realmWords(id, name)   -- the ways a line can name a realm: its id and each word of its name (4+ letters)
    local w = { [s(id):lower()] = true }
    for word in s(name):lower():gmatch("%a+") do if #word >= 4 and not STOP[word] then w[word] = true end end
    return w
end
local function names(lt, words)
    for word in pairs(words) do if lt:find("%f[%a]" .. word, 1) then return true end end
    return false
end
-- 493 (live #1109b492: 'the Holy Order demanded reparations from your realm' was backed by the REVERSE demand): where the line
-- names a realm - every position of its words ('your'/'you' for the listener) - so the actor must come before the move, the target after
local function spots(lt, words, listen)
    local at = {}
    for word in pairs(words) do
        local i = 1
        while true do
            local st = lt:find("%f[%a]" .. word, i)
            if not st then break end
            at[#at + 1] = st; i = st + 1
        end
    end
    if listen then
        local i = 1
        while true do
            local st = lt:find("%f[%a]your?%f[%A]", i)
            if not st then break end
            at[#at + 1] = st; i = st + 1
        end
    end
    return at
end
-- pure: the newest landed public move in the councils' book that this line names (both realms and the move), or nil.
-- book: A._infBook.book; realmName(id) -> display name; listener: the realm of the person spoken to ('your' names it)
function A.ClaimBacking(text, book, realmName, listener, now, maxAge)
    local lt = " " .. s(text):lower() .. " "
    local you = lt:find("%f[%a]your?%f[%A]") ~= nil
    local best
    for _, e in ipairs(type(book) == "table" and book or {}) do
        local words = type(e) == "table" and CLAIM_WORDS[s(e.kind)]
        local out = type(e) == "table" and s(e.out) or ""
        if words and not e.held and not e.covert and out ~= "" and not out:find("could not be carried out", 1, true)
            and not out:find("never took", 1, true) and tonumber(e.t) and (tonumber(now) or 0) - tonumber(e.t) <= (tonumber(maxAge) or 172800) then
            local a, b = s(e.fac), s(e.target)
            local mpos
            for _, mw in ipairs(words) do local st = lt:find(mw, 1, true); if st and (not mpos or st < mpos) then mpos = st end end
            local before, after = false, false   -- 493: the actor named before the move, the target after it
            if mpos then
                for _, p in ipairs(spots(lt, realmWords(a, realmName(a)), you and a == s(listener))) do if p < mpos then before = true end end
                for _, p in ipairs(spots(lt, realmWords(b, realmName(b)), you and b == s(listener))) do if p > mpos then after = true end end
            end
            if before and after and (not best or tonumber(e.t) > tonumber(best.t)) then best = e end
        end
    end
    return best
end
local claimSeen = {}
-- the dice's deceive merit for THIS line when the listener read it as a claim (aic_uix DndTurnCheck, CLAUDE CLAIM-MERIT hook)
function A.ClaimMerit(ctx, card)
    if tonumber(A.INTENT.claimMerit) ~= 1 then return 0 end
    local line = A._intentLine
    if type(line) ~= "table" or s(line.raw) ~= "claim" or s(line.text) == "" then return 0 end
    local book = A._infBook and A._infBook.book
    local function rname(id)
        local pic = A._strat and A._strat[id]
        if type(pic) == "table" and s(pic.name) ~= "" then return s(pic.name) end
        local ok, n = pcall(function() return A.FactionName and A.FactionName(id) end)
        return (ok and n) and tostring(n) or tostring(id)
    end
    local okN, tn = pcall(function() return GetCurTime and GetCurTime() end)
    local e = A.ClaimBacking(line.text, book, rname, type(ctx) == "table" and ctx.real_facid or nil, (okN and tonumber(tn)) or 0, A.CLAIM_K.maxAge)
    if not e then return 0 end
    if claimSeen[line.text] ~= s(e.ref) then
        claimSeen[line.text] = s(e.ref)
        log("CLAIM MERIT +" .. A.CLAIM_K.merit .. " on the deceive check - the record backs it: " .. s(e.ref) .. " " .. s(e.fac) .. " " .. s(e.kind) .. " " .. s(e.target))
    end
    return A.CLAIM_K.merit
end
A.ATTEMPT_KIND.plain = "ordinary talk - he is not trying to sway you"
-- the reading's words -> the dice (claim is the deceive check; a deal or plain talk is no roll)
local DICE = { bribe = "bribe", persuade = "persuade", threaten = "threaten", claim = "deceive", deceive = "deceive", poach = "poach", gift = "gift" }
local OWN_OK = { persuade = true, threaten = true, deceive = true }   -- his own people: no bribes, gifts or poaching (as the buttons)
local SUSPECT = { "threaten", "bribe", "deceive", "poach", "persuade" }   -- a second dodge: the most suspicious reading
-- the reader's instructions (measured: tools-side Stage A, v2 + unclear) - floor-model wording, one line of JSON back
A.INTENT_SYS = "You read what a player is TRYING to do in a conversation in a space game. The player is 'the commander'; he is speaking to an NPC."
    .. " Classify ONLY his latest line, using the earlier turns as context. Reply with JSON only:"
    .. ' {"intent": "none|gift|bribe|deal|persuade|threaten|claim|poach|unclear", "readings": "<if unclear: the two readings you are torn between>",'
    .. ' "offers": "<what he offers, or empty>", "wants": "<what he wants, or empty>", "demand": "clear|vague"}.'
    .. " unclear = ONLY when the line honestly reads two different ways and you cannot tell which he means (a veiled threat or a friendly warning;"
    .. " a hint at a bribe or small talk); never for a plain line."
    .. " gift = he gives them something and asks nothing in return."
    .. " bribe = he offers money or a favour, personally, for something they should not give (secrets, looking away, access, betraying their duty) -"
    .. " including a gift he just gave followed by such an ask."
    .. " deal = an open trade or contract: buying, selling, paying for a service, agreeing a price."
    .. " persuade = he argues, pleads or appeals to convince them to do something."
    .. " threaten = he pressures them with harm or consequences."
    .. " claim = he tells them something as fact that would change their decisions (news, warnings, credentials, who he is); it may be true or a lie."
    .. " poach = he tries to recruit them away from their employer to work for him; asking to end, pause or leave a contract with them is a deal, not poach."
    .. " none = questions (including about money already paid), orders to his own officers (even orders to spread a story or investigate),"
    .. " small talk, reports, thanks, refusals."
    .. " Money or goods given for their people, their station or their needs with nothing asked back is a gift, not a deal, even when he says what it is for;"
    .. " a deal is only when he gets goods, a service or information back."
    .. " Always fill 'wants' with what he asks of them in this line, even when the intent is none."
    .. " demand = vague ONLY when he bribes, threatens or argues but neither this line nor the earlier turns say what he wants them to"
    .. " do or give (make this easy for yourself; you know what I want); clear when the thing he wants is named anywhere."
local function ownOf(ctx) return s(ctx.npc_owned) == "1" or s(ctx.real_facid) == "player" end
local function whoOf(ctx)
    if ownOf(ctx) then return "his own officer" end
    local r = s(ctx.role or ctx.npc_role):lower()
    if r:find("representative", 1, true) then return "another realm's representative" end
    if r == "captain" then return "another realm's ship captain" end
    if r == "manager" then return "another realm's station manager" end
    return "another realm's " .. ((r ~= "") and r or "officer")
end
-- pure: the reader's messages (the line, who he speaks to, the last few turns - records too, so a gift just given is seen)
function A.IntentReaderMessages(ctx, text, history)
    local h, lines = type(history) == "table" and history or {}, {}
    local last = #h
    if last > 0 and type(h[last]) == "table" and h[last].role == "user" and trim(h[last].text) == trim(text) then last = last - 1 end
    for i = math.max(1, last - A.INTENT_K.turns + 1), last do
        local it = h[i]
        if type(it) == "table" and s(it.text) ~= "" then
            lines[#lines + 1] = ((it.role == "user") and "COMMANDER: " or (it.err and "RECORD: " or "NPC: ")) .. s(it.text):sub(1, 300)
        end
    end
    return { { role = "system", content = A.INTENT_SYS },
             { role = "user", content = "He is speaking to " .. whoOf(ctx) .. "."
                 -- 619 CLAIM-DICE-1: said only for his own people, on the reader's own line
                 .. (ownOf(ctx) and " To his own officer, telling them their duties, their authority, who they answer to or what to do is an order (none), not a claim." or "")
                 .. "\n" .. ((#lines > 0) and ("Earlier turns:\n" .. table.concat(lines, "\n") .. "\n") or "")
                 .. "His latest line: " .. trim(text) } }
end
-- pure: the reply -> { intent, readings{}, offers, wants } or nil (malformed: the words decide)
local KNOWN = { none = true, gift = true, bribe = true, deal = true, persuade = true, threaten = true, claim = true, poach = true, unclear = true }
-- 732 (live 720, 731 on OpenRouter): the reader names a line in its own words - "order" for an order to an officer, "persuasion",
-- "threat". A plain non-attempt (a question, a greeting) is none; a spelling variant is its attempt; an order or request to
-- someone who is not yours may still be a demand, so the words decide it as before (the log now says why).
A.INTENT_ALIAS = { question = "none", statement = "none",   -- an order, command or request is left to the words, as before
    greeting = "none", smalltalk = "none", small_talk = "none", chat = "none", information = "none", inform = "none", report = "none",
    persuasion = "persuade", persuading = "persuade", convince = "persuade", threat = "threaten", threatening = "threaten",
    intimidate = "threaten", intimidation = "threaten", bribery = "bribe", bribing = "bribe", gifting = "gift", present = "gift",
    negotiate = "deal", negotiation = "deal", offer = "deal", trade = "deal", warning = "claim", lie = "claim", recruit = "poach",
    recruitment = "poach" }
-- 738 (live 737, OpenRouter gpt-oss-120b, caught by the 734 log): the reader closed its object with ")" -
-- '{ "intent": "none", ... "demand": "clear" )'. An object that opens with "{" and ends in ")" has that one bracket put right
-- before it is read; nothing else is changed or guessed.
local function closeBracket(raw)
    local r = s(raw)
    if r:find("^%s*{") and r:find("%)%s*$") and not r:find("}%s*$") then r = r:gsub("%)(%s*)$", "}%1") end
    return r
end
A.IntentCloseBracket = closeBracket
-- 811 (live 811, OpenRouter gpt-oss-120b, governor turn at 1060995): the reply stopped inside its LAST field - the 185 bytes
-- end '"demand":"clear' with no closing quote or brace. Only that cut is closed: the object opens with "{", has no "}", and
-- ends on a whole demand word (clear / unclear), so every field before it is complete. Any other cut stays unread.
function A.IntentCloseCutTail(raw)
    local r = s(raw):gsub("%s+$", "")
    if not r:find("^%s*{") or r:find("}", 1, true) then return r end
    -- 817 (live 816, 1056153): cut right after the opening quote of that last field ('"demand":"', 133 bytes). Every field
    -- before it is whole; the empty demand reads as an unstated one (aic_intent: anything not "vague" is "clear").
    if r:find('"demand"%s*:%s*"$') then return r .. '"}' end
    local word, quoted = r:match('"demand"%s*:%s*"(%a+)(")$')
    if not word then word = r:match('"demand"%s*:%s*"(%a+)$') end
    if word ~= "clear" and word ~= "unclear" then return r end
    return r .. (quoted and "}" or '"}')
end
-- 741 (live 740: the same ")" reading still failed after 738): strict JSON refuses a raw line break inside a string, and the
-- reader writes them. A reading that fails is tried once more with its control characters as spaces.
local function decode(raw)
    if not A.DecodeJsonObject then return nil end
    if A.DecodeJsonLoose then
        local okL, dec, repaired = pcall(A.DecodeJsonLoose, raw)
        if okL and type(dec) == "table" and not repaired then return dec end
    end
    local body = s(raw):match(".*<|channel|>final<|message|>(.*)$") or s(raw)
    local stripped = body:gsub("<|[^|]*|>", " "):gsub("```[%a]*", " "):match("^%s*(.-)%s*$")
    local o = A.DecodeJsonObject(closeBracket(stripped))
    if type(o) == "table" then return o end
    o = A.DecodeJsonObject(closeBracket((stripped:gsub("%c", " "))))
    if type(o) == "table" or not A.PlainText then return o end
    -- 805 (live 804: a ")"-closed reading that decodes cleanly once retyped still failed in game): characters the log shows as
    -- spaces or nothing - a no-break space, a zero-width mark - are folded to plain ones and the reading tried a last time
    o = A.DecodeJsonObject(closeBracket((A.PlainText(stripped):gsub("%c", " "))))
    if type(o) == "table" then return o end
    -- review P3 (812): the cut-tail try folds no-break spaces and smart quotes first, like the 805 try above
    return A.DecodeJsonObject(A.IntentCloseCutTail(((A.PlainText and A.PlainText(stripped) or stripped):gsub("%c", " "))))
end
-- why a reply could not be used: "not JSON: <its start>" or "intent '<x>' is not one it knows" (log only; never shown to the player)
function A.IntentUnusable(raw)
    local o = decode(raw)
    if type(o) ~= "table" then   -- 734: the whole short reply; 741: control characters shown as \010 so the log hides nothing
        return "not JSON (" .. #s(raw) .. " chars): " .. s(raw):sub(1, 400):gsub("%c", function(c) return string.format("\\%03d", c:byte()) end)
    end
    return "intent '" .. s(o.intent):sub(1, 24) .. "' is not one it knows"
end
function A.IntentParse(raw)
    local o = decode(raw)
    if type(o) ~= "table" then return nil end
    local it = s(o.intent):lower():gsub("%s+", "")
    it = A.INTENT_ALIAS[it] or it
    if not KNOWN[it] then return nil end
    local rd = {}
    for w in s(o.readings):lower():gmatch("[a-z]+") do
        local d = (w == "warning") and "claim" or w
        if KNOWN[d] and d ~= "unclear" and d ~= "none" then
            local dup = false
            for _, x in ipairs(rd) do if x == d then dup = true end end
            if not dup then rd[#rd + 1] = d end
        end
    end
    return { intent = it, readings = rd, readingsText = s(o.readings):sub(1, 140), offers = s(o.offers):sub(1, 140), wants = s(o.wants):sub(1, 140),
             demand = (s(o.demand):lower():find("vague", 1, true)) and "vague" or "clear" }
end
local function wantsSomething(w) w = trim(w):lower(); return w ~= "" and w ~= "none" and w ~= "nothing" and w ~= "n/a" end
-- 708 (live 707, Dev Erris at PLN-510): "Yes. Release me from that contract by agreement." came back from the 4B listener as poach
-- ("wants: to be released from the contract"); a 5% roll succeeded and the station manager became the commander's informant while
-- his reply refused the release. Poaching changes whom someone serves, so the reading alone may not roll it: the line's own words
-- (aic_phrase's recruiting phrases) or the reading's own 'wants' must ask them to change sides. Otherwise the words decide this
-- line, as for an unreadable reading. A pressed POACH button still rolls it whatever the words.
local SIDE = { "%f[%a]work for", "%f[%a]work with h", "%f[%a]join", "%f[%a]serve", "%f[%a]service", "%f[%a]spy", "%f[%a]inform",
    "%f[%a]agent", "%f[%a]defect", "%f[%a]switch side", "%f[%a]change side", "%f[%a]come over", "%f[%a]sign on", "%f[%a]hire",
    "%f[%a]recruit", "%f[%a]betray", "%f[%a]leave h[ie][sr] ", "%f[%a]leave their ", "%f[%a]leave your ", "%f[%a]his crew", "%f[%a]his side" }
function A.PoachBacked(text, wants)
    local okC, cues = pcall(function() return A.AttemptCues and A.AttemptCues(text, false) end)
    if okC and type(cues) == "table" and cues.poach then return true end
    local w = " " .. s(wants):lower() .. " "
    for _, p in ipairs(SIDE) do if w:find(p) then return true end end
    return false
end
-- the decision (code, not words): the reading -> what this line is. A gift he just gave + anything he now wants of them = a bribe
-- (the gift is the price - PRICE-1); unclear -> they ask, once; a second dodge -> the most suspicious reading
function A.IntentDecide(res, ctx, text, now)
    local line = { text = trim(text), src = "reader" }
    if type(res) ~= "table" then return nil end
    local it, own = res.intent, ownOf(ctx)
    line.raw, line.wants, line.offers = it, res.wants, res.offers
    local fac = s(ctx.real_facid)
    if not own and (it == "none" or it == "persuade" or it == "deal" or it == "claim") and wantsSomething(res.wants)
        and tonumber(A.PATRON and A.PATRON.giftAsk) == 1 and A.GiftRecentTo then
        local g = A.GiftRecentTo(fac, now)
        if g then
            it, line.via = "bribe", "gift"
            A._giftBribeTurn = { text = trim(text), tx = g.tx, fac = fac, amt = g.amt }
        end
    end
    if own and (it == "persuade" or it == "deal" or it == "unclear" or it == "none") and A.LineIsKindness and A.LineIsKindness(text, ctx) then   -- 1214
        A._intentAsked = nil
        line.plain, line.kindness = true, true
        return line
    end
    if it == "unclear" then
        local asked = A._intentAsked
        local rd = (#(res.readings or {}) > 0) and res.readings or { "persuade" }
        if tonumber(A.INTENT.clarify) == 0 or (type(asked) == "table" and asked.tok == s(ctx.target) and asked.open) then
            local pick = rd[1]
            if tonumber(A.INTENT.clarify) ~= 0 then
                for _, sus in ipairs(SUSPECT) do
                    local hit
                    for _, r in ipairs(rd) do if DICE[r] == sus then hit = r; break end end
                    if hit then pick = hit; break end
                end
            end
            it, line.guessed = pick, true
            A._intentAsked = nil
        else
            line.unclear, line.readings = true, {}
            for _, r in ipairs(rd) do line.readings[#line.readings + 1] = (r == "claim") and "a claim he wants you to act on" or (r == "threaten" and "a threat" or (r == "bribe" and "an offer to buy you" or r)) end
            A._intentAsked = { tok = s(ctx.target), open = true }
            return line
        end
    else
        -- live #1106b355: pressure with no demand - they ask what he wants (once; a second vague line is rolled as read)
        local dk, asked = DICE[it], A._intentAsked
        if res.demand == "vague" and (dk == "threaten" or dk == "bribe" or dk == "persuade") and tonumber(A.INTENT.clarify) ~= 0
            and not (type(asked) == "table" and asked.tok == s(ctx.target) and asked.open) and not (own and dk == "bribe") then
            line.unclear, line.vague = true, dk
            line.readings = { (dk == "threaten") and "a threat" or ((dk == "bribe") and "an offer to buy you" or "an appeal") }
            A._intentAsked = { tok = s(ctx.target), open = true }
            return line
        end
        A._intentAsked = nil
    end
    if it == "poach" and not own and not A.PoachBacked(text, res.wants) then return nil, "poach" end   -- 708: the words decide
    local d = DICE[it]
    if d and own and not OWN_OK[d] then d = nil end
    if d and own and it == "claim" and tonumber(A.INTENT.ownClaims) ~= 0 then d = nil; line.direction = true end   -- 619 CLAIM-DICE-1
    if d then line.dice = d else line.plain = true end
    return line
end
-- a gift he gave this realm within the gift-then-ask window (aic_patronage's record; nil when none or already tied to an ask)
function A.GiftRecentTo(fac, now)
    local P = A._patron and A._patron.gifts or {}
    local t = tonumber(now) or ((GetCurTime and tonumber(GetCurTime())) or 0)
    local win = (A.PATRON_K and A.PATRON_K.giftAskS) or 1800
    for i = #P, 1, -1 do
        local g = P[i]
        if type(g) == "table" and g.fac == fac and (tonumber(g.t) or 0) >= t - win and not g.bribed then return g end
    end
    return nil
end
-- aic_menu onInput: read the line, then go on with the turn (at once when the reader is off, a button spoke, or ONLY THE BUTTONS)
function A.IntentReadThen(ctx, text, history, go)
    A._intentLine, A._aboutLine = nil, nil
    if A.JevOrderLineClear then A.JevOrderLineClear() end
    local function goNow() local ok, e = pcall(go); if not ok then log("the turn failed to go on: " .. tostring(e)) end end
    local rdr = tonumber(A.INTENT.reader) or 1   -- CLAUDE SPEC-JEV-1 (#202): SETTINGS > JEV reads in the listener's place (2 = the 1074 value)
    local forced = A._jevSkip
    A._jevSkip = nil
    if (rdr ~= 1 and rdr ~= 2) or (tonumber(A.INTENT.buttons) or 1) == 2 or type(ctx) ~= "table" or ctx.courier
        or not A.SendDirect or select(2, A.DeclaredFor(text)) == "button" then
        return goNow()
    end
    local done = false
    -- SPEC-JEV-3: when Jev order-gate is active on an owned captain, defer OrderStepPrefetch until Jev answers (~0.15s).
    local jevOrderGate = (not forced) and (rdr == 2 or (A.JevActive and A.JevActive("intent")))
        and A.JevOrderGateActive and A.JevOrderGateActive(ctx)
    -- GEMINI SAYDO-ROOT-1 Option A: start the cloud order reader concurrently with IntentRead (both read only the player's line).
    if A.OrderStepPrefetch and not forced and not jevOrderGate then pcall(A.OrderStepPrefetch, ctx, text) end
    -- CLAUDE SPEC-JEV-1 S1 (#202): JEV reads the line in one decision call; any failure hands this same line to the listener, once
    if not forced and (rdr == 2 or (A.JevActive and A.JevActive("intent"))) and A.JevIntentRead and A.JevIntentRead(ctx, text, history, function(jres, jwhy)
        if done then return end
        done = true
        if not jres then
            if jevOrderGate and A.OrderStepPrefetch then pcall(A.OrderStepPrefetch, ctx, text) end
            log("READ (jev) failed (" .. s(jwhy) .. ") - the listener reads this line")
            A._jevSkip = true
            return A.IntentReadThen(ctx, text, history, go)
        end
        A._aboutLine = jres.about and { text = trim(text), target = s(ctx.target), p = jres.about } or nil   -- #278 slice 3: read by aic_romance.lua and aic_personal.lua
        local orec = (jevOrderGate and A.JevOrderLineRecord) and A.JevOrderLineRecord(ctx, text, jres) or nil
        if jevOrderGate and (not orec or orec.isOrder ~= false) and A.OrderStepPrefetch then
            pcall(A.OrderStepPrefetch, ctx, text)
        end
        local jline, jdec = A.IntentDecide(jres, ctx, text)
        A._intentLine = jline
        local aNote = ""
        if jres.about then
            local bk, bp = "?", -1
            for k, v in pairs(jres.about) do if k ~= "ask" and k ~= "favour" and v > bp then bk, bp = k, v end end
            aNote = " | about=" .. bk .. string.format(" %.2f", bp)
        end
        local oNote = orec and (" | order=" .. ((orec.p ~= nil) and string.format("%.2f", orec.p) or "?")
            .. ((s(orec.family) ~= "") and ("/" .. s(orec.family)) or "")) or ""
        log("READ (jev) \"" .. trim(text):sub(1, 80) .. "\" -> " .. s(jres.intent) .. ((jline and jline.via) and " + the gift he just gave" or "")
            .. ((jline and jline.vague) and " - NO DEMAND: they ask what he wants" or ((jline and jline.unclear) and (" - UNCLEAR (" .. table.concat(jline.readings, " / ") .. "): they ask") or ""))
            .. " | dice: " .. (jline and s(jline.dice or (jline.unclear and "none - they ask" or "none")) or ("the words decide (" .. s(jdec) .. ")")) .. oNote .. aNote)
        goNow()
    end) then return end
    A.SendDirect(A.IntentReaderMessages(ctx, text, history), { max_tokens = A.INTENT_K.maxTok, role = "upkeep", cat = "conv", p2Schema = "intent" }, function(ok, reply)   -- CODEX LAYERS-1 P2 + GEMINI AGENT-WAYS SPEC-P2-API-2
        if done then return end
        done = true
        local res = ok and A.IntentParse(reply) or nil
        if A._jevShadow and A.JevShadowRead then pcall(A.JevShadowRead, ctx, text, history, res) end   -- CLAUDE SPEC-JEV-1 (dev shadow)
        local line, why
        if res then line, why = A.IntentDecide(res, ctx, text) end
        A._intentLine = line
        if line then
            log("READ \"" .. trim(text):sub(1, 80) .. "\" -> " .. s(res.intent) .. (line.via and " + the gift he just gave" or "")
                .. (line.vague and (" - NO DEMAND (" .. line.vague .. " that never says what he wants): they ask what he wants")
                    or (line.unclear and (" - UNCLEAR (" .. table.concat(line.readings, " / ") .. "): they ask") or ""))
                .. (line.guessed and " - unclear again: the more suspicious reading" or "")
                .. " | dice: " .. s(line.dice or (line.unclear and "none - they ask" or "none")) .. " | wants: " .. s(res.wants):sub(1, 80))
        elseif why == "poach" then
            log("READ \"" .. trim(text):sub(1, 80) .. "\" -> poach, but neither the line nor the reading asks them to change sides (wants: "
                .. s(res.wants):sub(1, 80) .. ") - the words decide this line")
        else
            log("READ failed (" .. (ok and (res and "declined" or A.IntentUnusable(reply)) or "no answer") .. ") - the words decide this line")
            -- 805 (live 804: a reading that looked well formed in the log still failed): the bytes the log cannot show
            if ok and not res and type(reply) == "string" then
                local _, hi = reply:gsub("[\128-\255]", "")
                log("READ failed bytes: " .. #reply .. " total, " .. hi .. " non-ASCII, first " .. table.concat({ reply:byte(1, 4) }, ",")
                    .. ", last " .. table.concat({ reply:byte(math.max(1, #reply - 3), #reply) }, ","))
            end
        end
        goNow()
    end)
end

log("aic_intent.lua loaded")
