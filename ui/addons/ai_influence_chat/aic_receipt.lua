-- ============================================================================================
-- AI INFLUENCE - THE REPLY WAITS FOR THE RECEIPT (#641)
--
-- Ken, 2026-10-23: "the receipt might show refused, but the NPC did accept that. It didn't check if that ship was even
-- real ... that would leave the player thinking that something was right, and then only later find out that it
-- actually was wrong." Live: "order two of your Asps to escort the ship QQQ-999" -> the captain said "Understood, two
-- of our Asp fighters will form an escort for ship QQQ-999" while the engine REFUSED all four steps; the refusal only
-- reached him on the NEXT turn (#566 receipts).
--
-- Now a reply whose turn dispatched orders is HELD until the engine's receipt (AIChat.order_outcome) comes back - the
-- same moment, in practice. Everything acknowledged: the reply goes out as written. Anything refused: he is asked ONCE
-- to say it again honestly (the council re-ask pattern) - what could not be done and why. If that fails, his reply goes
-- out with the refusal stated beneath it. No receipt within a few seconds: the reply goes out marked as not confirmed,
-- and his card keeps the mark until a later receipt settles it (#884).
-- Floor model (GPT-OSS-120B): the rewrite prompt is short, plain, and its answer is plain text, validated for length.
-- ============================================================================================

AI_Influence = AI_Influence or {}
local function log(m) if DebugError then DebugError("[AICHAT][RECEIPT] " .. tostring(m)) end end
local function now() return (GetCurRealTime and GetCurRealTime()) or 0 end

AI_Influence.RECEIPT_WAIT_S = 4
-- #884 m10 the mark on a reply whose receipt has not come (shown to the player, kept on his card)
AI_Influence.RECEIPT_UNCONFIRMED = "[No confirmation yet]"

-- pure: is this SKIPPED receipt step a priority/protection withholding (standing, unconfirmed,
-- direct-precedence, player recon, protected wing/fleet), rather than a benign unchanged-mission
-- no-op or immediate safety-work skip?
local WITHHELD_SKIP_PATTERNS = {
    "standing instruction",
    "orders in force cannot be confirmed",
    "direct orders in force take precedence",
    "does not authorize replacing these direct orders",
    "carrying out your reconnaissance order",
    "earlier direct task has changed",
    "contains ships with protected orders",
    "includes ships with protected orders",
    "clarification is needed",
}
function AI_Influence.ReceiptWithheldStep(step)
    local status, reason = tostring(step or ""):match("^%s*[^:]+:%s*([%u_]+)%f[%W]%s*%-?%s*(.*)$")
    if status ~= "SKIPPED" then return false end
    local low = tostring(reason or ""):lower()
    if low:find("already has a mission from ", 1, true)
        or low:find("that mission remains in force", 1, true)
        or low:find("must finish its immediate safety", 1, true) then
        return false
    end
    for _, pat in ipairs(WITHHELD_SKIP_PATTERNS) do
        if low:find(pat, 1, true) then return true end
    end
    return false
end

-- pure: the priority/protection withheld SKIPPED steps, in crew language
function AI_Influence.ReceiptWithheldSteps(lines)
    local held = {}
    for step in string.gmatch(tostring(lines or ""), "([^;]+)") do
        if AI_Influence.ReceiptWithheldStep(step) then
            local s = step:gsub("^%s+", ""):gsub("%s+$", "")
            s = AI_Influence.InWorld and AI_Influence.InWorld(s) or s:gsub("AIC ", "")
            held[#held + 1] = s:sub(1, 160)
        end
    end
    return held
end

-- pure: the steps that did not happen, from an outcome line ("step 1 escort to X: REFUSED - why; step 2 ...")
function AI_Influence.ReceiptBad(lines)
    local bad = {}
    for step in string.gmatch(tostring(lines or ""), "([^;]+)") do
        local status = step:match("^%s*[^:]+:%s*([%u_]+)%f[%W]")
        if status == "REFUSED" or status == "FAILED"
            or (status == "SKIPPED" and AI_Influence.ReceiptWithheldStep(step)) then
            local s = step:gsub("^%s+", ""):gsub("%s+$", "")
            s = AI_Influence.InWorld and AI_Influence.InWorld(s) or s:gsub("AIC ", "")   -- #643 what a crew would say
            bad[#bad + 1] = s:sub(1, 160)
        end
    end
    return bad
end

-- pure: accepted acknowledgements, in crew language; queued orders need later evidence of objective completion.
function AI_Influence.ReceiptDone(lines)
    local ok = {}
    for step in string.gmatch(tostring(lines or ""), "([^;]+)") do
        local status = step:match("^%s*[^:]+:%s*([%u_]+)%f[%W]")
        if status == "ACCEPTED" then
            local s = step:gsub("^%s+", ""):gsub("%s+$", "")
            s = AI_Influence.InWorld and AI_Influence.InWorld(s) or s:gsub("AIC ", "")
            ok[#ok + 1] = s:sub(1, 160)
        end
    end
    return ok
end

-- pure: does a reply say the orders were NOT carried out? (#645 live: every step ACCEPTED, and he said "the order
-- cannot be carried out - MXP-577 does not exist on our charts ... LKA-385 will remain on standby")
local REFUSAL_WORDS = { "cannot be carried out", "can't be carried out", "could not be carried out", "cannot comply", "can't comply",
    "unable to", "cannot issue", "can't issue", "cannot be executed", "could not be executed", "will remain on standby",
    "remain on standby", "remains on standby", "not possible", "i cannot", "i can't", "was refused", "were refused", "was rejected",
    "were rejected", "does not exist", "doesn't exist", "is not a known", "not on our charts", "not in our fleet" }
function AI_Influence.ReplyClaimsRefusal(reply)
    local low = tostring(reply or ""):lower()
    for _, w in ipairs(REFUSAL_WORDS) do
        if low:find(w, 1, true) then return w end
    end
    return nil
end

-- CODEX726 WING-SPEECH: only a real accepted departure can contradict current formation.
function AI_Influence.ReceiptFormationConflict(reply, lines)
    local ships, departures, byId, accepted, seen = {}, {}, {}, 0, {}
    for step in tostring(lines or ""):gmatch("([^;]+)") do
        local status = step:match("^%s*[^:]+:%s*([%u_]+)%f[%W]")
        if status == "ACCEPTED" and not seen[step] then
            accepted, seen[step] = accepted+1, true
            local id, name = step:match("to%s+(%u%u%u%-%d%d%d):%s*ACCEPTED%s*%-%s*(.-)%s+now%s+")
            if id then
                local ship=byId[id]
                if not ship then
                    ship={id=id:lower(),name=name:lower()}
                    byId[id]=ship;ships[#ships+1]=ship
                end
                if not ship.departed and step:find(" leaves the wing of ",1,true) then
                    ship.departed=true;departures[#departures+1]=ship
                    local parent=step:match(" leaves the wing of (.-) for ")
                    if parent then ships[#ships+1]={name=parent:lower()} end
                end
            end
        end
    end
    if #departures == 0 then return end
    -- CODEX731: keep an explicit subject through a coordinated predicate list.
    -- Only an unambiguous named assignment can supply the next sentence's pronoun.
    local aliases, names = {}, {}
    local function clean(s) return (tostring(s or ""):gsub("[()]"," "):gsub("%s+"," "):match("^%s*(.-)%s*$"):gsub("^the%s+","")) end
    local function alias(s, ship)
        s=clean(s)
        if s=="" then return end
        if names[s]==nil then aliases[#aliases+1]=s;names[s]=ship
        elseif names[s]~=ship then names[s]=false end -- duplicate names cannot resolve a ship
    end
    for _,ship in ipairs(ships) do
        alias(ship.id,ship);alias(ship.name,ship)
        if ship.id then alias(ship.name.." "..ship.id,ship);alias(ship.id.." "..ship.name,ship) end
    end
    table.sort(aliases,function(a,b) return #a>#b end)
    local function subject(s, prior)
        s=clean(s):gsub("’", "\'") -- CONTRACTED-SUBJECT-739: typography does not change the pronoun.
        for _,n in ipairs(aliases) do
            if s:sub(1,#n)==n and (s:sub(#n+1,#n+1)=="" or s:sub(#n+1,#n+1):match("%s")) then
                return names[n],s:sub(#n+1):match("^%s*(.-)%s*$"),true
            end
        end
        for _,p in ipairs({"she","he","it"}) do
            if s==p or s:sub(1,#p+1)==p.." " then return prior,s:sub(#p+1):match("^%s*(.-)%s*$"),true end
            local tail=s:match("^"..p.."'ll%s+(.+)$")
            if tail then return prior,"will "..tail,true end
        end
        if accepted==1 and (s=="ship" or s:sub(1,5)=="ship ") then
            local tail=s:sub(5):match("^%s*(.-)%s*$")
            if tail=="" or tail:match("^will%f[%A]") or tail:match("^is%f[%A]") or tail:match("^does%f[%A]")
                or tail:match("^shall%f[%A]") or tail:match("^not%f[%A]") then return departures[1],tail,true end
        end
        return nil,s,false
    end
    local function mentions(part)
        local found
        local remaining=clean(part) -- REVIEW100c: resolve longest name+ID before its overlapping short alias.
        for _,n in ipairs(aliases) do
            local at=1
            while true do
                local start,finish=remaining:find(n,at,true)
                if not start then break end
                if not remaining:sub(start-1,start-1):match("[%w_%-]") and not remaining:sub(finish+1,finish+1):match("[%w_%-]") then
                    if not names[n] or (found and found~=names[n]) then return nil,true end
                    found=names[n]
                    remaining=remaining:sub(1,start-1)..string.rep(" ",finish-start+1)..remaining:sub(finish+1)
                end
                at=finish+1
            end
        end
        return found,false
    end
    local prior, priorStop, priorNegative
    local forms={"maintain formation","maintains formation","maintaining formation","keep formation","keeps formation","keeping formation",
        "stay in formation","stays in formation","staying in formation","remain in formation","remains in formation","remaining in formation"}
    for part, stop in tostring(reply or ""):lower():gmatch("([^.!?;\n]+)([.!?;\n]?)") do
        part=part:match("^%s*(.-)%s*$")
        local later=part:find("%f[%a]after%f[%A]") or part:find("%f[%a]when%f[%A]") or part:find("%f[%a]once%f[%A]")
            or part:find("%f[%a]if%f[%A]") or part:find("%f[%a]unless%f[%A]")
        local active,negative=priorStop==";" and prior or nil,priorStop==";" and priorNegative or false
        if stop~="?" and not later and not part:find('"',1,true) then
            local clauses=part:gsub(",%s*","\n"):gsub("%s+and%s+","\nand "):gsub("%s+but%s+","\nbut "):gsub("%s+or%s+","\nor ")
            for clause in clauses:gmatch("[^\n]+") do
                clause=clause:match("^%s*(.-)%s*$")
                local join=clause:match("^(%a+)%s")
                if join=="and" or join=="but" or join=="or" then clause=clause:sub(#join+1):match("^%s*(.-)%s*$") end
                local first,word
                for _,f in ipairs(forms) do
                    local a,b=clause:find(f,1,true)
                    if a and not clause:sub(a-1,a-1):match("%a") and not clause:sub(b+1,b+1):match("%a") and (not first or a<first) then first,word=a,f end
                end
                local prefix=first and clause:sub(1,first-1):match("^%s*(.-)%s*$") or clause
                local who,tail,explicit=subject(prefix,prior)
                local continuing=(join=="and" or join=="but" or join=="or") and
                    (prefix:match("^patrol%f[%A]") or prefix:match("^sweep%f[%A]") or prefix:match("^report%f[%A]"))
                if explicit then active,negative=who,false
                elseif prefix~="" and not continuing and not prefix:match("^(will)%f[%A]") and not prefix:match("^is%f[%A]")
                    and not prefix:match("^shall%f[%A]") and not prefix:match("^not%f[%A]") and not prefix:match("^never%f[%A]")
                    and not prefix:match("^still%f[%A]") and not prefix:match("^also%f[%A]") then active=nil end
                if tail:find("%f[%a]not%f[%A]") or tail:find("%f[%a]never%f[%A]") or tail:find("won't",1,true)
                    or tail:find("isn't",1,true) or tail:find("doesn't",1,true) or tail:find("cannot",1,true) or tail:find("can't",1,true) then negative=true
                elseif join=="but" or tail:find("^will%f[%A]") or tail:find("^is%f[%A]") or tail:find("^shall%f[%A]") then negative=false end
                if word and active and active.departed and not negative then return word end
            end
            local mentioned,ambiguous=mentions(part)
            prior=not ambiguous and (active or (part:find("^i am assigning%s") and mentioned)) or nil
        else prior=nil end
        priorStop,priorNegative=stop,negative
    end
end
-- END CODEX726 WING-SPEECH

-- pure: the re-ask when he said "can't" but the action was accepted (not proof of objective completion).
function AI_Influence.ReceiptDonePrompt(who, said, ok)
    return "You are " .. tostring(who or "an officer") .. ", speaking to your commander, the player. You just told them:\n\""
        .. tostring(said or "") .. "\"\nBut these reports acknowledge the actions:\n- " .. table.concat(ok or {}, "\n- ")
        .. "\nAn acknowledgement confirms acceptance, not objective completion. A ship 'now on' a duty has been assigned"
        .. " that duty; this does not prove arrival, docking, delivery, a destroyed target or mission completion."
        .. " State only the progress or result the reports establish. Preserve actual immediate changes, such as a new"
        .. " ship name, when reported. A ship reported as leaving its wing has actually left that formation for this order;"
        .. " do not say it is maintaining formation. A later return is not confirmed by that departure."
        .. " Do not invent later success to correct the earlier refusal."
        .. " Say it again, in the same voice, in one to three sentences: correct what contradicts the reports and distinguish an accepted"
        .. " order from a completed task. Speak as an officer on the bridge: about ships, charts and orders."
        .. " Answer with ONLY what you say - no quotes, no JSON."
end

-- pure: the one re-ask. Plain text in, plain text out.
-- #681b live: the reason went in as "step 1 delegate: NOT DONE - ..." and came back as "an officer cannot delegate a task
-- to themselves, leaving step one incomplete". The step numbers go; the officer is told the notes are notes.
function AI_Influence.ReceiptRewritePrompt(who, said, bad, coa, facts, ways, acted)
    local plain = {}
    for i, l in ipairs(bad or {}) do plain[i] = (tostring(l):gsub("^step %d+%s*", "")) end
    return "You are " .. tostring(who or "an officer") .. ", speaking to your commander, the player. You just told them:\n\""
        .. tostring(said or "") .. "\"\nBut these new orders could NOT be carried out on this turn (staff notes - never quote them, never say"
        .. " 'step', 'executed', 'delegate' or 'refused'; say what they mean as a person would):\n- "
        .. table.concat(plain, "\n- ")
        -- CODEX RELIEF-REPEAT: a refused re-proposal is not a report that an earlier patrol never ran.
        .. "\nThese results describe only the new attempts on this turn. They are not proof that an earlier duty never began or has stopped."
        .. " If a repeated instruction was refused, say you could not issue it again. Do not assert that an earlier duty continues"
        .. " without a current report of that duty. Do not assume a failed attempt left earlier orders unchanged."
        .. " Any accepted actions remain separate from these refused attempts."
        -- END CODEX RELIEF-REPEAT
        .. ((facts and facts ~= "") and ("\nWHAT YOU HAVE (engine facts - the only ships and equipment you may build a plan on): " .. tostring(facts)) or "")
        -- #750 the ways he really has, computed for this refusal: offer these, in his own words, and nothing else
        .. ((type(ways) == "table" and #ways > 0) and ("\nTHE WAYS YOU REALLY HAVE (offer only these, in your own words - anything else does not exist):\n- "
            .. table.concat(ways, "\n- ")) or "")
        -- #752 a bold officer already took one of them by himself: THAT one is under way (a real order went out)
        .. ((acted and acted ~= "") and ("\nYOU HAVE ALREADY ACTED on your own judgement: " .. tostring(acted) .. ". That order IS under way"
            .. " - say so plainly, why you chose it, and that the commander can countermand it.") or "")
        .. (coa and coa ~= ""
            -- #745 Ken: "don't come to me with problems, come to me with solutions" - the blocker, then COAs, by his confidence
            and ("\nSay it again, in the same voice: tell your commander plainly what could not be carried out and why, and do not"
                .. " claim that a refused new order is underway. " .. tostring(coa) .. " Keep it to a short spoken reply - a few sentences, no headings or lists.")
            or ("\nSay it again, in the same voice, in one to three sentences: tell your commander plainly which orders could not be"
                .. " carried out and why, and do not claim that a refused new order is underway. If it helps, ask what they want instead."))
        .. " Speak as an officer on the bridge: about ships, charts and orders."
        .. " Answer with ONLY what you say - no quotes, no JSON."
end

-- pure: the fallback note under the original reply (game voice, short)
function AI_Influence.ReceiptNote(bad)
    if not bad or #bad == 0 then return nil end
    local first = tostring(bad[1]):gsub("^step %d+ ", "")
    return "[Not carried out: " .. first .. ((#bad > 1) and (" (+" .. (#bad - 1) .. " more)") or "") .. "]"
end

-- pure: is a rewrite usable? (non-empty, not a JSON blob, not absurdly short)
function AI_Influence.ReceiptRewriteOk(txt)
    txt = tostring(txt or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #txt < 12 or txt:sub(1, 1) == "{" then return nil end
    return (txt:gsub('^"(.*)"$', "%1"))
end

-- UI-15: acknowledgement is a game record, never part of the officer's speech.
function AI_Influence.ReceiptAcceptedText(reply, lines)
    local text, first, count, seen = tostring(reply or ""), nil, 0, {}
    for raw in tostring(lines or ""):gmatch("([^;]+)") do
        raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
        local step = not seen[raw] and AI_Influence.ReceiptDone(raw)[1]
        if step then
            count, seen[raw] = count + 1, true
            first = first or tostring(step):gsub("^step %d+ ", "")
                :gsub("\r", " "):gsub("\n", " "):gsub("%[", "("):gsub("%]", ")")
        end
    end
    if not first then return text end
    -- Keep the established bounded summary: full step details stay in the
    -- engine's outcome/audit. Per-step copies can evict the officer's facts.
    local note = "[Confirmed: " .. first .. ((count > 1) and (" (+" .. (count - 1) .. " more)") or "") .. "]"
    if not text:find(note, 1, true) then text = text .. "\n" .. note end
    return text
end

local function turnId(v)
    return (type(v) == "string" and v ~= "" and #v <= 128) and v or nil
end
local function receiptToken(p)
    local s = tostring(p.seed or "")
    if s == "" or s == "nil" then return nil end
    return "npc" .. s:gsub("%-", "m")
end
function AI_Influence.ReceiptMatches(a, p)
    local want, got, tok = turnId(a.turn), turnId(p.turn), receiptToken(p)
    -- A tagged protocol never falls back to a time window or a missing actor.
    if want or got then return want ~= nil and want == got and tok ~= nil and tok == tostring(a.token or "") end
    return not tok or not a.token or tok == tostring(a.token)
end
local function receiptCard(token, mutator)
    if not token then return end
    if AI_Influence.WithCard then
        AI_Influence.WithCard(token, function(card)
            if mutator(card) == false then return AI_Influence._cardSkipWrite end
        end)
    elseif AI_Influence.LoadCard and AI_Influence.StoreCard then
        AI_Influence.LoadCard(token, function(card)
            if mutator(card) ~= false then AI_Influence.StoreCard(token, card) end
        end)
    end
end
local function bindTurn(a)
    if not a.turn then return end
    receiptCard(a.token, function(card)
        local ts = type(card) == "table" and card.turns
        local t = type(ts) == "table" and ts[#ts]
        if type(t) ~= "table" or t.role ~= "assistant" or t.text ~= a.reply
            or (t.receiptTurn and t.receiptTurn ~= a.turn) then return false end
        t.receiptTurn = a.turn
        return true
    end)
end

-- #884 m10 pure: what a reply already shown as not confirmed becomes on his card when its receipt comes after all - as
-- written when it was accepted (the #645 note when he claimed refusal), with a refusal stated beneath it when rejected.
-- nil = this receipt confirms nothing (the mark stays).
function AI_Influence.ReceiptLateText(reply, lines)
    reply = tostring(reply or "")
    local bad = AI_Influence.ReceiptBad(lines)
    if #bad > 0 then
        local note = AI_Influence.ReceiptNote(bad)
        if not reply:find(note, 1, true) then reply = reply .. "\n" .. note end
        return AI_Influence.ReceiptAcceptedText(reply, lines)
    end
    local ok = AI_Influence.ReceiptDone(lines)
    if #ok == 0 then return nil end
    return AI_Influence.ReceiptAcceptedText(reply, lines)
end

-- the held turn: { reply, onReply, token, who, t }
AI_Influence._awaitOutc = nil
AI_Influence._lastOutc = nil   -- { p, t } - an outcome that arrived before the reply was ready to be held
AI_Influence._lastTraffic = AI_Influence._lastTraffic or {}   -- { [reqtag] = { rec, t } }
AI_Influence._unconfOutc = nil   -- #884 m10 { token, reply, text, who } - the last reply shown before its receipt came
AI_Influence._unconfOwed = nil   -- #884 m10 true = a closed reply's order may still answer: no new reply can be settled

local function trafficReceiptLine(rec)
    if type(rec) ~= "table" then return "" end
    if rec.ok then
        local tgt = tostring(rec.target or "")
        local sec = tostring(rec.sec or "")
        return "traffic intercept: ACCEPTED - patrol " .. tostring(rec.patrol or "")
            .. (tgt ~= "" and (" -> " .. tgt) or "")
            .. (sec ~= "" and (" in " .. sec) or "")
    end
    return "traffic intercept: REFUSED - " .. tostring(rec.reason or rec.why or "the intercept could not be launched")
end
-- #884 m10 the window closes unsettled: his card keeps the mark, and until some receipt comes the next one could be this
-- reply's (late receipts arrive in order) - so no later reply is settled by it
local function closeUnconf(why)
    local u = AI_Influence._unconfOutc
    if not u then return end
    AI_Influence._unconfOutc = nil
    AI_Influence._unconfOwed = true
    log("unconfirmed reply of " .. tostring(u.who) .. " stays marked (" .. tostring(why) .. ")")
end

-- #886 the card keeps what he actually said to the player - for a rewrite that does not go through deliver() (the re-answer)
function AI_Influence.ReceiptStoreSaid(token, old, new)
    if new == old or not token then return end
    local function fix(card)
        if type(card) == "table" and type(card.turns) == "table" then
            for i = #card.turns, 1, -1 do
                local t = card.turns[i]
                if type(t) == "table" and t.role == "assistant" and t.text == old then t.text = new; return true end
            end
        end
        return false
    end
    -- #886 review (regressions 8): the per-card lane - a raw load/store here could undo another write to his card in the same frame
    if AI_Influence.WithCard then AI_Influence.WithCard(token, fix)
    elseif AI_Influence.LoadCard and AI_Influence.StoreCard then
        AI_Influence.LoadCard(token, function(card) if fix(card) then AI_Influence.StoreCard(token, card) end end)
    end
end
local function deliver(a, text, why)
    text = AI_Influence.ReceiptAcceptedText(text, a.receiptLines)
    local newer = AI_Influence._awaitOutc and AI_Influence._awaitOutc ~= a
    if AI_Influence._awaitOutc == a then AI_Influence._awaitOutc = nil end   -- #886 never release another turn's held reply
    log("reply released (" .. why .. ")")
    if text ~= a.reply or a.turn then
        receiptCard(a.token, function(card)
            if type(card) ~= "table" or type(card.turns) ~= "table" then return false end
            for i = #card.turns, 1, -1 do
                local t = card.turns[i]
                local match = type(t) == "table" and t.role == "assistant" and
                    ((a.turn and t.receiptTurn == a.turn) or (not a.turn and not t.receiptTurn and t.text == a.reply))
                if match then t.text = text; t.unconfirmed = a.unconfirmed or nil; return true end
            end
            return false
        end)
    end
    if a.onReply and not a.superseded and not (a.turn and newer) then pcall(a.onReply, true, text) end
end

local function promotionDisposition(items)
    local primary, office
    for _, it in ipairs(type(items) == "table" and items or {}) do
        if type(it) == "table" then
            if it.kind == "playeroffice" then office = office or it else primary = primary or it end
        end
    end
    return primary or office, office
end
local function promotionNotes(primary, office)
    local s = primary and AI_Influence.ReceiptPromoNote and AI_Influence.ReceiptPromoNote(primary) or ""
    if office and office ~= primary and AI_Influence.ReceiptPromoNote then s = s .. "\n" .. AI_Influence.ReceiptPromoNote(office) end
    return s
end
local function promotionReasons(primary, office)
    local s = primary and AI_Influence.ReceiptPromoWhy and AI_Influence.ReceiptPromoWhy(primary) or ""
    if office and office ~= primary and AI_Influence.ReceiptPromoWhy then s = s .. "\n" .. AI_Influence.ReceiptPromoWhy(office) end
    return s
end
-- CODEX SAYDO-HONEST: a correction must acknowledge the absent order, not just paraphrase assent.
local function unissuedHonest(text, a)
    if AI_Influence.UnissuedShipClaim and AI_Influence.UnissuedShipClaim(text, a.orderText, a.ctx) then return false end
    if AI_Influence.HasAffirmativePromise and AI_Influence.HasAffirmativePromise(text) then return false end
    local low = tostring(text):lower()
    for part in low:gmatch("[^.!?;]+") do
        if part:find("%f[%a]orders?%f[%A]") and (part:find("i have not issued", 1, true)
            or part:find("i have not given", 1, true) or part:find("i haven't issued", 1, true)
            or part:find("i haven't given", 1, true) or part:find("no new order", 1, true)) then return true end
    end
    return false
end
-- END CODEX SAYDO-HONEST
-- CODEX732 KNOWN-HULL: the short refusal briefing must not erase a real
-- player hull which the original named-ships provider already distinguished
-- from command scope. This read-only census never authorizes an order.
local function knownHulls(a)
    if a._knownHulls ~= nil then return a._knownHulls end
    a._knownHulls = {}
    local ctx = type(a.ctx) == "table" and a.ctx or {}
    if tostring(ctx.npc_owned or "") ~= "1" or ctx.courier
        or not AI_Influence.OwnShipList or not AI_Influence.SaidShipId
        or not AI_Influence.SaidShipName or not AI_Influence.OwnShipPick then return a._knownHulls end
    local said = " " .. tostring(a.orderText or ctx._said or ""):gsub("[%p]", " ") .. " "
    local low = said:lower()
    local ok, list = pcall(AI_Influence.OwnShipList)
    if not ok or type(list) ~= "table" then return a._knownHulls end
    local seen = {}
    for _, e in ipairs(list) do
        if type(e) == "table" and tostring(e.id or ""):match("^%u%u%u%-%d%d%d$") then
            local first = AI_Influence.SaidShipName(low, said, e.name)
            local byId = AI_Influence.SaidShipId(low, e.id)
            if not seen[e.id] and (byId or (first and AI_Influence.OwnShipPick(list, first) == e.id)) then
                seen[e.id] = true
                a._knownHulls[#a._knownHulls + 1] = { id = e.id, name = tostring(e.name or e.id),
                    unique = AI_Influence.OwnShipPick(list, tostring(e.name or "")) == e.id }
            end
        end
    end
    return a._knownHulls
end
local function scopeHulls(a)
    local out = {}
    for _, e in ipairs(knownHulls(a)) do
        for line in tostring(a._hullRefusal or ""):gmatch("[^;\n]+") do
            local low = line:lower()
            local p = " " .. low:gsub("[%p]", " ") .. " "
            local named = AI_Influence.SaidShipId(p, e.id)
                or (e.unique and p:find(" " .. e.name:lower() .. " ", 1, true))
            if named and (low:find("under your command", 1, true)
                or low:find("under this commander", 1, true)) then
                out[#out + 1] = e
                break
            end
        end
    end
    return out
end
local function knownHullFacts(a)
    local names = {}
    for _, e in ipairs(scopeHulls(a)) do names[#names + 1] = e.name .. " (" .. e.id .. ")" end
    if #names == 0 then return "" end
    return "\nNAMED PLAYER HULLS (read-only fleet observation for this turn): " .. table.concat(names, "; ")
        .. ". These hulls were observed among the player's ships when this turn was prepared; their existence is separate from your command."
        .. " An order refused for command scope does not mean a hull is absent or destroyed."
        .. " The command-resource list above is not the player's entire fleet. Do not invent other hulls or force totals."
end
local function knownHullDenial(text, a)
    local low = tostring(text or ""):lower():gsub("’", "'"):gsub('".-"', " "):gsub("“.-”", " ")
    local function words(s) return ((" " .. tostring(s):lower():gsub("[%p]", " ") .. " "):gsub("%s+", " ")) end
    for part, stop in low:gmatch("([^.!?;]+)([.!?;]?)") do
        local scope = part:find("under my command", 1, true) or part:find("in my wing", 1, true)
            or part:find("in my current roster", 1, true) or part:find("in my roster", 1, true)
            or part:find("%f[%a]available%f[%A]")
        if stop ~= "?" and not scope and not part:find("%f[%a]if%f[%A]") and not part:find("you said", 1, true) then
            for _, e in ipairs(scopeHulls(a)) do
                local p, id, name = words(part), words(e.id), words(e.name)
                -- Replace only the actual named hull, longest identity first.
                p = p:gsub(name .. id:sub(2), " @ship ")
                p = p:gsub(id, " @ship ")
                if e.unique then p = p:gsub(name, " @ship ") end
                for _, article in ipairs({ "", "a ", "an ", "the " }) do
                    local ship = article .. "@ship "
                    if p:find("there is no " .. ship, 1, true)
                        or p:find("there are no " .. ship, 1, true) then return true end
                    for _, lead in ipairs({ "i don t have ", "i do not have ", "we don t have ", "we do not have ", "we have no " }) do
                        if p:find(lead .. ship .. "in our fleet", 1, true)
                            or p:find(lead .. ship .. "in the fleet", 1, true) then return true end
                    end
                end
                if p:find("@ship does not exist", 1, true) or p:find("@ship doesn t exist", 1, true)
                    or p:find("@ship is not in our fleet", 1, true)
                    or p:find("@ship isn t in our fleet", 1, true) then return true end
            end
        end
    end
    return false
end
-- END CODEX732 KNOWN-HULL

-- GEMINI SAYDO-ROOT-1: verb-level contradiction between accepted engine action and officer speech.
-- Live 816: 'Eidolon will remain stationary' passed beside 'step 1 withdraw: ACCEPTED - Eidolon now on Flee'.
local VERB_MOTION = {
    withdraw = true, goto_sector = true, move = true, dock = true, attack = true, engage = true,
    patrol = true, explore = true, recon = true, follow = true, escort = true, ["return"] = true,
}
local CLAIM_STATIONARY = {
    "remain stationary", "remains stationary", "remaining stationary", "stay stationary", "staying stationary",
    "stationary", "holding position", "hold position", "holding here", "staying put", "stay put",
    "staying here", "remaining in place", "remain in place", "standing by here", "maintaining position",
    "maintain position", "not moving", "will hold here", "we are holding", "i am holding",
}
local CLAIM_MOTION = {
    "withdrawing", "fleeing", "pulling back", "falling back", "setting course", "heading to", "heading for",
    "moving to", "flying to", "en route to", "underway to", "docking at", "commencing patrol",
    "patrolling", "engaging", "attacking",
}
function AI_Influence.ReceiptVerbConflict(reply, lines)
    local hasHold, hasMotion = false, false
    for step in tostring(lines or ""):gmatch("([^;]+)") do
        local verb, status = step:match("^%s*step%s+%d+%s+(%S+).-:.-([%u_]+)%f[%W]")
        if not status then
            verb, status = step:match("^%s*step%s+%d+%s+(%S+)[^:]*:%s*([%u_]+)%f[%W]")
        end
        if status == "ACCEPTED" and verb then
            local vl = verb:lower()
            if vl == "hold" then hasHold = true
            elseif VERB_MOTION[vl] then hasMotion = true end
        end
    end
    if hasHold == hasMotion then return nil end
    local patterns = hasMotion and CLAIM_STATIONARY or CLAIM_MOTION
    local low = tostring(reply or ""):lower():gsub("\226\128\153", "'")
    for part, stop in low:gmatch("([^.!?;\n]+)([.!?;\n]?)") do
        part = part:match("^%s*(.-)%s*$")
        local skip = (stop == "?") or part:find('"', 1, true)
            or part:find("%f[%a]if%f[%A]") or part:find("%f[%a]unless%f[%A]")
            or part:find("%f[%a]after%f[%A]") or part:find("%f[%a]before%f[%A]")
            or part:find("%f[%a]asked%f[%A]") or part:find("%f[%a]were%f[%A]")
            or part:find("%f[%a]was%f[%A]") or part:find("%f[%a]had been%f[%A]")
        if not skip then
            local clauses = part:gsub(",%s*", "\n"):gsub("%s+and%s+", "\n"):gsub("%s+but%s+", "\n"):gsub("%s+or%s+", "\n")
            for clause in clauses:gmatch("[^\n]+") do
                clause = clause:match("^%s*(.-)%s*$")
                local negated = clause:find("%f[%a]not%f[%A]") or clause:find("%f[%a]never%f[%A]")
                    or clause:find("won't", 1, true) or clause:find("isn't", 1, true)
                    or clause:find("no longer", 1, true) or clause:find("instead of", 1, true)
                    or clause:find("rather than", 1, true)
                    or clause:find("breaking from", 1, true) or clause:find("leaving", 1, true)
                    or clause:find("cancelling", 1, true) or clause:find("canceling", 1, true)
                    or clause:find("stopping", 1, true) or clause:find("halting", 1, true)
                    or clause:find("aborting", 1, true) or clause:find("breaking off", 1, true)
                for _, p in ipairs(patterns) do
                    local a, b = clause:find(p, 1, true)
                    if a and not clause:sub(a - 1, a - 1):match("%a") and not clause:sub(b + 1, b + 1):match("%a") then
                        -- "not moving" itself contains "not" as part of the stationary claim
                        if p == "not moving" or not negated then
                            return p
                        end
                    end
                end
            end
        end
    end
    return nil
end
-- END GEMINI SAYDO-ROOT-1

-- GEMINI #149 r3: say-do check on the ACCEPTED traffic-intercept direction.
-- Live Build 943: status was ok=1 while the officer claimed scans showed no freighter and asked for a designation.
local TRAFFIC_CONFLICT_PHRASES = {
    "scans show no", "sensors show no", "scopes show no", "radar shows no", "gravidar shows no",
    "show no ", "shows no ", "showing no ", "detected no ", "detect no ", "found no ", "find no ", "locate no ",
    "cannot locate", "can't locate", "could not locate", "unable to locate",
    "cannot find", "can't find", "could not find", "unable to find",
    "nothing on scopes", "nothing on radar", "nothing on sensors",
    "nothing in range", "none in range", "none within", "not within range", "not within immediate range", "out of range",
    "no target", "no matching ", "no contacts",
    "need a specific", "need the specific", "need a designation", "need its designation",
    "need a target", "need the target", "need a ship id", "need an id", "need its id", "need a registration",
    "provide a designation", "provide the designation", "provide a specific", "provide a target", "provide a ship",
    "give me a designation", "give me a specific", "give me a target",
    "specify a ship", "specify the ship", "specify a vessel", "specify the vessel",
    "specify a freighter", "specify the freighter", "specify a trader", "specify the trader",
    "specify a target", "specify the target", "specify a designation", "specify the designation",
    "which ship", "which vessel", "which freighter", "which trader", "which target",
    "without a specific", "without a designation", "without a target",
    "until you specify", "once you provide",
    "cannot intercept", "can't intercept", "could not intercept", "unable to intercept",
    "cannot halt", "can't halt", "could not halt", "cannot stop", "can't stop", "could not stop",
    "will not intercept", "won't intercept", "intercept cannot", "intercept can't", "intercept could not",
    "not dispatching", "have not dispatched", "haven't dispatched", "did not dispatch", "didn't dispatch",
    "no patrol available", "no patrol free", "no escort available",
}
local TRAFFIC_ABSENCE_NOUNS = {
    "freighter", "freighters", "trader", "traders", "hauler", "haulers",
    "vessel", "vessels", "ship", "ships", "merchant", "merchants",
    "transport", "transports", "convoy", "convoys", "miner", "miners",
}
local TRAFFIC_ABSENCE_CONTEXT = {
    "there is no", "there are no", "there's no", "have no", "has no", "see no",
    "show no", "shows no", "showing no", "detect no", "find no",
    "within", "in range", "in immediate", "on scopes", "on radar", "on sensors",
    "on gravidar", "nearby", "in the sector", "in this sector", "detected",
    "located", "available", "assigned", "designated",
}
function AI_Influence.ReceiptTrafficConflict(reply, lines)
    local hasTrafficOk = false
    for step in tostring(lines or ""):gmatch("([^;]+)") do
        local head = step:match("^%s*([^:]+:%s*[%u_]+)%f[%W]")
        if head and head:lower():match("^traffic%s+intercept:%s*accepted$") then
            hasTrafficOk = true
            break
        end
    end
    if not hasTrafficOk then return nil end
    local low = tostring(reply or ""):lower():gsub("\226\128\153", "'"):gsub('".-"', " ")
    for part in low:gmatch("([^.!?\n]+)") do
        part = part:match("^%s*(.-)%s*$")
        local skip = (part == "")
            or part:find("^%s*if%f[%A]") or part:find("^%s*unless%f[%A]")
            or part:find("^%s*should%f[%A]") or part:find("in case", 1, true)
            or part:find("%f[%a]if%f[%A]")
        if not skip then
            local clauses = part:gsub(",%s*", "\n"):gsub("%s+and%s+", "\n"):gsub("%s+but%s+", "\n"):gsub("%s+or%s+", "\n")
            for clause in clauses:gmatch("[^\n]+") do
                clause = clause:match("^%s*(.-)%s*$")
                for _, p in ipairs(TRAFFIC_CONFLICT_PHRASES) do
                    local a, b = clause:find(p, 1, true)
                    if a and not clause:sub(a - 1, a - 1):match("%a") and (p:sub(-1) == " " or not clause:sub(b + 1, b + 1):match("%a")) then
                        return p
                    end
                end
                if not clause:find("%f[%a]yet%f[%A]") and not clause:find("problem", 1, true)
                    and not clause:find("delay", 1, true) and not clause:find("trouble", 1, true) then
                    local hasCtx = false
                    for _, cw in ipairs(TRAFFIC_ABSENCE_CONTEXT) do
                        if clause:find(cw, 1, true) then hasCtx = true; break end
                    end
                    if hasCtx then
                        for _, noun in ipairs(TRAFFIC_ABSENCE_NOUNS) do
                            if clause:find("%f[%a]no%s+[%w_%-%s']*%f[%a]" .. noun .. "%f[%A]") then
                                return "no " .. noun
                            end
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function resolve(a, p)
    -- #641b a step refused before it went out rides with the engine's receipt for the rest of the turn
    if a.refused and a.refused ~= "" then
        local q = {}
        for k, v in pairs(p) do q[k] = v end
        q.lines = tostring(p.lines or "") .. "; " .. AI_Influence.RefusedHereLines(a.refused)
        a.refused, p = nil, q
    end
    a.receiptLines = p.lines
    local bad = AI_Influence.ReceiptBad(p.lines)
    a._hullRefusal = table.concat(bad, "\n") -- CODEX732: only the actual scope refusal, never an accepted step.
    local namedFacts = knownHullFacts(a)
    local formation = AI_Influence.ReceiptFormationConflict(a.reply, p.lines)
    if #bad == 0 then
        -- NAMED-PATROL-736: a clean acknowledgement for another hull cannot back the requested hull's promise.
        -- Fail closed to the real acknowledgement record; never undo or invent an engine action.
        local request, matched, other = a.requestedActor, false, false
        if request and tostring(request.id or ""):match("^%u%u%u%-%d%d%d$") then
            for step in tostring(p.lines or ""):gmatch("[^;]+") do
                local verb, id = step:match("%d+%s+(%S+)%s+to%s+(%u%u%u%-%d%d%d):%s*ACCEPTED%f[%W]")
                if verb == request.verb then
                    if id == request.id then matched = true else other = true end
                end
            end
            if other and not matched then
                return deliver(a, "[Not confirmed for " .. tostring(request.name or "ship") .. " " .. request.id
                    .. ": the acknowledgement names another ship.]", "named recipient differs from accepted actor")
            end
        end
        -- #886 the orders went out, the promotion did not: the records' answer, in his voice
        if a.withheld and AI_Influence.ReceiptPromo and AI_Influence.ReceiptPromo(a, a.withheld) then return end
        -- #645 the mirror case: the actions were accepted, and he says they could not be
        -- GEMINI SAYDO-ROOT-1: also catch verb-level contradiction (e.g. 'stationary' + withdraw ACCEPTED).
        -- GEMINI #149 r3: also catch accepted traffic intercept paired with target denial / ask-for-designation.
        local claim = AI_Influence.ReplyClaimsRefusal(a.reply)
        local verbConflict = AI_Influence.ReceiptVerbConflict and AI_Influence.ReceiptVerbConflict(a.reply, p.lines) or nil
        local trafficConflict = AI_Influence.ReceiptTrafficConflict and AI_Influence.ReceiptTrafficConflict(a.reply, p.lines) or nil
        local ok = AI_Influence.ReceiptDone(p.lines)
        if #ok > 0 then
            local vlist, vseen = {}, {}
            for step in tostring(p.lines or ""):gmatch("([^;]+)") do
                local v, st = step:match("^%s*step%s+%d+%s+(%S+)[^:]*:%s*([%u_]+)%f[%W]")
                if st == "ACCEPTED" and v and not vseen[v:lower()] then
                    vseen[v:lower()] = true; vlist[#vlist + 1] = v:lower()
                end
            end
            if #vlist > 0 then
                log("SAYDO officer=" .. tostring(a.who or "?"):gsub("[%c|]", " ")
                    .. " verb=" .. table.concat(vlist, ",")
                    .. " conflict=" .. tostring(verbConflict or trafficConflict or "none")
                    .. " reply=" .. tostring(a.reply or ""):gsub("[%c|]", " "):sub(1, 140))
            end
        end
        if (formation or verbConflict or trafficConflict) and #ok > 0 and not AI_Influence.SendDirect then
            return deliver(a, "", (formation and "departure" or "action contradiction") .. " confirmed - no transport to correct speech")
        end
        if (claim or formation or verbConflict or trafficConflict) and #ok > 0 and AI_Influence.SendDirect then
            log("held reply contradicts accepted action (\"" .. (claim or formation or verbConflict or trafficConflict) .. "\") but the actions were acknowledged - asking " .. tostring(a.who) .. " to say it again")
            a.rewriting = true
            local prompt = AI_Influence.ReceiptDonePrompt(a.who, a.reply, ok)
            if verbConflict then
                prompt = prompt .. "\nYour previous line contradicted the acknowledged action (\"" .. tostring(verbConflict)
                    .. "\"). State the actual acknowledged action accurately; do not claim to hold when moving/withdrawing or claim to move when holding."
            end
            if trafficConflict then
                prompt = prompt .. "\nYour previous line denied finding a target, asked for a designation, or refused the intercept (\""
                    .. tostring(trafficConflict) .. "\"), while the traffic intercept WAS acknowledged and dispatched."
                    .. " Confirm the dispatched patrol and target accurately; do not claim no target was found, ask for a designation, or claim the target has already halted."
            end
            return AI_Influence.SendDirect({ { role = "system", content = prompt } }, { max_tokens = 600, role = "upkeep", cat = "conv", reask = "done" },   -- CODEX LAYERS-1 P2
                function(okc, reply)
                    local txt = okc and AI_Influence.ReceiptRewriteOk(reply) or nil
                    if txt and not AI_Influence.ReplyClaimsRefusal(txt)
                        and not AI_Influence.ReceiptFormationConflict(txt, p.lines)
                        and not (AI_Influence.ReceiptVerbConflict and AI_Influence.ReceiptVerbConflict(txt, p.lines))
                        and not (AI_Influence.ReceiptTrafficConflict and AI_Influence.ReceiptTrafficConflict(txt, p.lines)) then
                        deliver(a, txt, "rewritten after the accepted acknowledgement")
                    else
                        deliver(a, (formation or verbConflict or trafficConflict) and "" or a.reply, "rewrite unusable - acknowledgement added")
                    end
                end)
        end
        return deliver(a, a.reply, "no refused steps in the receipt")
    end
    log("held reply contradicts the receipt: " .. #bad .. " step(s) refused - asking " .. tostring(a.who) .. " to say it again")
    local _pitem, _office = promotionDisposition(a.withheld)
    local function failedRewrite()
        -- CODEX SAYDO-HONEST: repeating the contradicted claim beside a note still reads as a broken order.
        if a.unissued then return "I have not issued a new ship order on this turn." end
        local office = _office and AI_Influence.PromoOfficeReplyClaims
            and AI_Influence.PromoOfficeReplyClaims(a.reply, true)
        -- GB3: the Governor's refused orders get a factual fallback when the single rewrite is unavailable.
        local governor = AI_Influence.OfficeRefusalReply and AI_Influence.OfficeRefusalReply(a, bad)
        return (governor or (((office or formation or knownHullDenial(a.reply, a)) and "" or (a.reply .. "\n")) .. AI_Influence.ReceiptNote(bad)))
            .. (_pitem and ("\n" .. promotionNotes(_pitem, _office)) or "")
    end
    if not AI_Influence.SendDirect then
        return deliver(a, failedRewrite(), "no transport - note added")
    end
    a.rewriting = true
    -- #752 a bold officer does not wait to be told: he takes the first real way round it himself (his own initiative:
    -- cmdid = his ship, so its receipt is his, not this held turn's)
    local acted
    if a.bold and p.cmdid and p.cmdid ~= "" and AI_Influence.CoaAct and AI_Influence.BuildOrderPayload then
        local step, words = AI_Influence.CoaAct(bad, a.ctx)
        if step then
            local pay = AI_Influence.BuildOrderPayload({ step }, p.cmdid)
            if pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", pay) end) then
                acted = words
                log("BOLD " .. tostring(a.who) .. " acts on his own judgement: " .. tostring(step.verb) .. " " .. tostring(step.target or ""))
            end
        end
    end
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.ReceiptRewritePrompt(a.who, a.reply, bad, a.coa, a.facts,
        AI_Influence.CoaWays and AI_Influence.CoaWays(bad, a.ctx) or nil, acted)
        .. namedFacts -- CODEX732: preserve known existence outside the shorter command roster.
        .. (formation and ("\nALSO, THESE IMMEDIATE CHANGES ARE CONFIRMED:\n- "
            .. table.concat(AI_Influence.ReceiptDone(p.lines), "\n- ")
            .. "\nThe departing ship has left its wing for this order. Correct the formation claim; a later return is not confirmed.") or "")
        .. (_pitem and ("\nALSO, ABOUT THE PROMOTION: " .. promotionReasons(_pitem, _office)) or "") } }, { max_tokens = 600, role = "upkeep", cat = "conv", reask = "rewrite" },   -- CODEX LAYERS-1 P2
        function(ok, reply)
            local txt = ok and AI_Influence.ReceiptRewriteOk(reply) or nil
            if txt and formation and AI_Influence.ReceiptFormationConflict(txt, p.lines) then txt = nil end
            if txt and a.unissued and not unissuedHonest(txt, a) then txt = nil end -- CODEX SAYDO-HONEST
            if txt and knownHullDenial(txt, a) then txt = nil end -- CODEX732: no false fleet denial.
            -- #886 review (laws D9): the records held the promotion - a rewrite that refuses it in his own name is not used
            if txt and _pitem and AI_Influence.PromoOwnRefusal and AI_Influence.PromoOwnRefusal(txt) then
                log("rewrite refuses the promotion in his own name - not used")
                txt = nil
            end
            if txt and _office and AI_Influence.PromoOfficeRewriteHonest
                and not AI_Influence.PromoOfficeRewriteHonest(txt) then txt = nil end
            if txt then
                deliver(a, txt, "rewritten after the receipt")
            else
                deliver(a, failedRewrite(), "rewrite unusable - note added")
            end
        end)
end

-- #780 A WITHHELD PROMOTION IS A REFUSAL TOO. Live (Ken's screenshot): the rank gate withheld "promotion to Commodore"
-- (no order is ever sent, so no engine receipt) and Ho t'Plt still said "promotion to Commodore accepted; I will update
-- my rank". The gate's withheld notes become this turn's receipt: a reply that already declines goes out as written; one
-- that does not is asked ONCE to say it again honestly (the #641 rewrite), else the refusal is stated beneath it.
-- pure: the notes -> receipt lines ("step 1 promotion to Commodore: REFUSED - the regulations require ...")
function AI_Influence.WithheldLines(notes)
    local parts = {}
    for _, n in ipairs(notes or {}) do
        local rank, why = tostring(n):match("^Promotion to (.-) withheld %- (.+)$")
        if rank then parts[#parts + 1] = "step " .. (#parts + 1) .. " promotion to " .. rank .. ": REFUSED - " .. why end
    end
    return table.concat(parts, "; ")
end
-- -> true when it took the reply over (it will be delivered by the rewrite path)
function AI_Influence.ReceiptWithheld(a, notes)
    local lines = AI_Influence.WithheldLines(notes)
    if lines == "" or AI_Influence.ReplyClaimsRefusal(a.reply) then return false end
    a.t = now()
    log("reply claims a promotion the regulations withheld - asking " .. tostring(a.who) .. " to say it again")
    resolve(a, { lines = lines })
    return true
end

-- #641b A STEP REFUSED BEFORE IT WENT OUT IS A REFUSAL TOO. Live (2026-10-29): Ho t'Plt was told to order Helios PKR-814,
-- an officer seated two levels below him; the order loop refused it ("you have no PKR-814 under your command") and nothing
-- was dispatched, so no engine receipt came and his reply went out as written: "Sir, ordering Helios PKR-814 to patrol
-- Argon Prime as directed." The refusal becomes this turn's receipt: a reply that already declines goes out as written; one
-- that does not is asked ONCE to say it again honestly (the #641 rewrite), else the refusal is stated beneath it. A turn
-- that also dispatched orders carries the refusal into the engine's receipt (resolve) and into the no-receipt mark.
-- pure: the refusal (one or more, "; "-joined) -> receipt lines
function AI_Influence.RefusedHereLines(why)
    local parts = {}
    for one in string.gmatch(tostring(why or ""), "([^;]+)") do
        one = one:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        if one ~= "" then parts[#parts + 1] = "the order you named: REFUSED - " .. one end
    end
    return table.concat(parts, "; ")
end
-- -> true when it took the reply over (it will be delivered by the rewrite path)
function AI_Influence.ReceiptRefusedHere(a, why)
    a._hullRefusal = why -- CODEX732: a real scope refusal is not a native loss.
    local lines = AI_Influence.RefusedHereLines(why)
    if lines == "" or (not a.unissued and AI_Influence.ReplyClaimsRefusal(a.reply)
        and not knownHullDenial(a.reply, a)) then return false end
    a.t = now()
    log("reply claims an order refused before it went out - asking " .. tostring(a.who) .. " to say it again")
    resolve(a, { lines = lines })
    return true
end

-- #886 A PROMOTION THE RECORDS DID NOT TAKE. Live (Ho t'Plt): his "I accept" was rewritten into "cannot be effected" by the
-- generic order rewrite, which lost three of four requirements and never said a field promotion was open. Now: a reply that
-- claims the rank is asked ONCE to say what the records did (never a refusal in his own name); one that claims nothing, or
-- already says the regulations hold it, goes out as written. -> true when it took the reply over
function AI_Influence.ReceiptPromo(a, items)
    local it, office = promotionDisposition(items)
    if not it or not AI_Influence.PromoReplyClaims then return false end
    local claim, definite
    if office and office == it then
        if AI_Influence.PromoOfficeRewriteHonest(a.reply) then return false end
        claim = AI_Influence.PromoOfficeReplyClaims(a.reply, true)
        local ans = AI_Influence.PromoAnswer and AI_Influence.PromoAnswer(nil, a.reply)
        if not claim and ans == "accept" then claim = "accepting the rejected office" end
        definite = claim ~= nil
    else
        claim, definite = AI_Influence.PromoReplyClaims(a.reply)
    end
    if not claim or (not definite and AI_Influence.PromoReplyHonest(a.reply)) then return false end
    a.t = now()
    -- Never re-release an unequivocal false grant when a rewrite fails. This is the
    -- records' voice only; no acceptance/refusal is fabricated as the officer's speech.
    local fallback = (definite and "" or (a.reply .. "\n")) .. promotionNotes(it, office)
    if not AI_Influence.SendDirect then
        deliver(a, fallback, "no transport - the records' note")
        return true
    end
    a.rewriting = true
    log("reply claims a promotion the records did not take (" .. tostring(it.kind) .. ") - asking " .. tostring(a.who) .. " to say it again")
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.ReceiptPromoPrompt(a.who, a.reply, it)
        .. ((office and office ~= it) and ("\nALSO: " .. AI_Influence.ReceiptPromoWhy(office)) or "") } }, { max_tokens = 600, role = "upkeep", cat = "conv", reask = "promotion" },   -- CODEX LAYERS-1 P2
        function(ok, reply)
            local txt = ok and AI_Influence.ReceiptPromoRewriteOk(reply, it) or nil
            if txt and office and not AI_Influence.PromoOfficeRewriteHonest(txt) then txt = nil end
            if txt then deliver(a, txt, "rewritten after the records (promotion)")
            else deliver(a, fallback, "rewrite unusable - the records' note") end
        end)
    return true
end

local function trySettle(a)
    if (a.waitOrder and not a.orderOutcome) or (a.waitTraffic and not a.trafficOutcome) then
        return false
    end
    local p = {}
    if type(a.orderOutcome) == "table" then
        for k, v in pairs(a.orderOutcome) do p[k] = v end
    end
    local lines = tostring(p.lines or "")
    if a.waitTraffic and type(a.trafficOutcome) == "table" then
        local tline = trafficReceiptLine(a.trafficOutcome)
        if tline ~= "" then
            lines = (lines ~= "") and (lines .. "; " .. tline) or tline
        end
    end
    p.lines = lines
    resolve(a, p)
    return true
end

-- called by the conversation when its turn dispatched orders, INSTEAD of handing the reply over
function AI_Influence.AwaitOrders(a)
    knownHulls(a) -- CODEX732: freeze this turn before its asynchronous receipt.
    a.t = now()
    a.turn = turnId(a.turn)
    a.waitOrder = (a.ordersOut ~= false)
    a.waitTraffic = (type(a.trafficReqTag) == "string" and a.trafficReqTag ~= "")
    AI_Influence._awaitOutc = a
    bindTurn(a)
    closeUnconf("newer orders")   -- #884 m10 a receipt from here on cannot be told apart from theirs
    if a.waitOrder then
        local lo = AI_Influence._lastOutc
        if lo and lo.p.auto ~= "1" and AI_Influence.ReceiptMatches(a, lo.p)
            and (a.turn or (a.t - lo.t) < AI_Influence.RECEIPT_WAIT_S) then
            AI_Influence._lastOutc = nil
            a.orderOutcome = lo.p
        end
    end
    if a.waitTraffic then
        local lt = AI_Influence._lastTraffic and AI_Influence._lastTraffic[a.trafficReqTag] or nil
        if lt and (a.t - (lt.t or 0)) < 30 then
            AI_Influence._lastTraffic[a.trafficReqTag] = nil
            a.trafficOutcome = lt.rec
        end
    end
    if trySettle(a) then return end
    log("reply held for the receipt (" .. tostring(a.who) .. ")")
end

function AI_Influence.ReceiptOnTrafficStatus(rec)
    local tag = type(rec) == "table" and tostring(rec.reqtag or "") or ""
    if tag == "" then return false end
    local a = AI_Influence._awaitOutc
    if a and not a.rewriting and a.waitTraffic and a.trafficReqTag == tag then
        AI_Influence._unconfOwed = nil
        a.trafficOutcome = rec
        if not trySettle(a) then
            log("traffic status recorded for " .. tostring(a.who) .. "; awaiting order outcome")
        end
        return true
    end
    local ts = now()
    AI_Influence._lastTraffic = AI_Influence._lastTraffic or {}
    for k, v in pairs(AI_Influence._lastTraffic) do
        if type(v) ~= "table" or (ts - (v.t or 0)) > 30 then
            AI_Influence._lastTraffic[k] = nil
        end
    end
    AI_Influence._lastTraffic[tag] = { rec = rec, t = ts }
    return false
end

-- #884 m10 the player's next line closes the last unconfirmed reply. The conversation calls this before it loads his card
-- for the new turn (a settle after that load would be undone by the turn's own store) and before anything is dispatched.
function AI_Influence.ReceiptTurn(token)
    local a = AI_Influence._awaitOutc
    if a then a.superseded = true end   -- a delayed rewrite may update history, never a newer exchange
    closeUnconf("the conversation moved on")
end

-- #884 m10 the receipt of a reply already shown as not confirmed. The player has heard it, so nothing is said again: his
-- card is settled (the mark goes; a refusal is stated beneath it). Matched by the receipt's own officer, never guessed.
local function settleLate(p)
    local u = AI_Influence._unconfOutc
    local seed = tostring(p.seed or "")
    if not u or seed == "" or seed == "nil" then return false end
    local tok = "npc" .. string.gsub(seed, "%-", "m")
    if u.token ~= tok then return false end
    local text = AI_Influence.ReceiptLateText(tostring(u.text or u.reply):gsub("\n%[No confirmation yet%]", ""), p.lines)
    if not text then return false end
    AI_Influence._unconfOutc = nil
    log("late receipt for " .. tostring(u.who) .. " - his unconfirmed reply is settled on his card")
    local function settle(card)
        if type(card) == "table" and type(card.turns) == "table" then
            for i = #card.turns, 1, -1 do
                local t = card.turns[i]
                -- the reply as said too: the mark's own store may not have landed yet
                if type(t) == "table" and t.role == "assistant" and (t.text == u.text or t.text == u.reply) then
                    t.text = text; t.unconfirmed = nil
                    return true
                end
            end
        end
        log("late receipt: the unconfirmed reply is no longer on " .. tostring(u.who) .. "'s card - nothing changed")
        return false
    end
    -- the same receipt writes his card twice more in this frame (KnowMint's ledger, OrderOutcome's memory of a refusal):
    -- the per-card lane runs the writes one after another - a raw load/store would undo theirs, or theirs this
    if AI_Influence.WithCard then
        AI_Influence.WithCard(u.token, settle)
    elseif AI_Influence.LoadCard and AI_Influence.StoreCard then
        AI_Influence.LoadCard(u.token, function(card) if settle(card) then AI_Influence.StoreCard(u.token, card) end end)
    end
    return true
end

-- Tagged late receipts can find their persisted marked row even after a reload
-- has removed the volatile waiter. They never guess from identical spoken text.
local function settleTagged(p)
    local turn, tok = turnId(p.turn), receiptToken(p)
    if not turn or not tok then return end
    receiptCard(tok, function(card)
        local hit
        for _, t in ipairs(type(card) == "table" and card.turns or {}) do
            if type(t) == "table" and t.role == "assistant" and t.unconfirmed and t.receiptTurn == turn then
                if hit then return false end   -- ambiguous persisted identity: change neither
                hit = t
            end
        end
        if not hit then return false end
        local text = AI_Influence.ReceiptLateText(tostring(hit.text or ""):gsub("\n%[No confirmation yet%]", ""), p.lines)
        if not text then return false end
        hit.text, hit.unconfirmed = text, nil
        return true
    end)
    local u = AI_Influence._unconfOutc
    if u and u.token == tok and u.turn == turn then AI_Influence._unconfOutc = nil end
end

-- called by AI_Influence.OrderOutcome for every receipt
function AI_Influence.ReceiptArrived(p)
    if tostring(p.auto) == "1" then return end   -- an officer's own initiative is not the player's conversation
    local a, tagged = AI_Influence._awaitOutc, turnId(p.turn)
    if a and a.waitOrder and not a.rewriting and AI_Influence.ReceiptMatches(a, p) then
        if a.waitTraffic then
            AI_Influence._unconfOwed = nil
            a.orderOutcome = p
            if not trySettle(a) then
                log("order receipt held for " .. tostring(a.who) .. "; awaiting traffic status")
            end
            return
        end
        AI_Influence._unconfOwed = nil
        return resolve(a, p)
    end
    if tagged then
        settleTagged(p)
        if a then return end   -- another turn's receipt is never offered to this waiter
    else
        AI_Influence._unconfOwed = nil   -- legacy receipts retain their explicitly limited arrival-order policy
        if a and not AI_Influence.ReceiptMatches(a, p) then return end
        if settleLate(p) then return end
    end
    AI_Influence._lastOutc = { p = p, t = now() }
end

-- the safety net: no receipt in time (no eligible ship, MD not loaded) - the reply goes out MARKED as not confirmed.
-- #884 m10 it went out as written, which read as "done". The mark rides to his card; a later receipt settles it.
function AI_Influence.ReceiptTick()
    local a = AI_Influence._awaitOutc
    if a and not a.rewriting and (now() - (a.t or 0)) > AI_Influence.RECEIPT_WAIT_S then
        if a.trafficOutcome and not a.trafficOutcome.ok then
            local tl = trafficReceiptLine(a.trafficOutcome)
            if a.orderOutcome then
                local merged = tostring(a.orderOutcome.lines or "")
                a.orderOutcome.lines = (merged ~= "") and (merged .. "; " .. tl) or tl
                return resolve(a, a.orderOutcome)
            end
            return resolve(a, { lines = tl })
        end
        local text = a.reply .. "\n" .. AI_Influence.RECEIPT_UNCONFIRMED
        -- #641b what was refused before it went out is known now: stated beneath, whatever the engine says later
        if a.refused and a.refused ~= "" then
            local note = AI_Influence.ReceiptNote(AI_Influence.ReceiptBad(AI_Influence.RefusedHereLines(a.refused)))
            if note then text = text .. "\n" .. note end
        end
        if a.trafficOutcome then
            text = AI_Influence.ReceiptAcceptedText(text, trafficReceiptLine(a.trafficOutcome))
        end
        if a.orderOutcome then
            local lateTxt = AI_Influence.ReceiptLateText(text, a.orderOutcome.lines)
            if lateTxt then text = lateTxt end
        end
        a.unconfirmed = true
        -- a later receipt from him settles it - unless an older order still owes its receipt (that one could be it)
        AI_Influence._unconfOutc = (a.waitOrder ~= false) and (a.token and (a.turn or not AI_Influence._unconfOwed)) and { token = tostring(a.token), turn = a.turn, reply = a.reply, text = text, who = a.who } or nil
        if a.token and AI_Influence._unconfOwed then log("an older order still owes its receipt - the reply of " .. tostring(a.who) .. " stays marked") end
        deliver(a, text, "no receipt within " .. AI_Influence.RECEIPT_WAIT_S .. " s - shown as not confirmed")
    end
end
if RegisterEvent then RegisterEvent("aic.http.update", function() pcall(AI_Influence.ReceiptTick) end) end

log("aic_receipt.lua loaded")
