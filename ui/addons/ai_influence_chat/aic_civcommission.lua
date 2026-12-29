-- aic_civcommission.lua - CIVIL-CREW-2 slice 3 (Ken 2026-11-26; Claude, Gemini offline): A CIVILIAN PILOT TAKES A COMMISSION
-- ONLY IF THEY WANT IT. Civilian crew (miners, traders, builders - SETTINGS "Civilian pilots serve as" CIVILIAN CREW) fly outside
-- the navy. Ken: "their entire lives should be excluded from the military stuff unless they want to be commissioned to the navy".
--   1. The commander offers one of his civilian pilots a commission in conversation ("would you take a commission?", "join the
--      navy as an officer"). On that turn the pilot is told what is offered and that their own answer decides.
--   2. After the reply, one short background read of THE PILOT'S OWN WORDS decides: accepted, declined or undecided. What they
--      said is what happens - say and do cannot part.
--   3. Accepted: a Lieutenant's commission recorded in the corps (RankSet kind=commission, the corps' commissioned list) - from
--      then on they serve as an officer. Declined: they stay civilian crew. Undecided: nothing changes.
-- Governed by the existing "Civilian pilots serve as" (only CIVILIAN CREW offers this). Background model call: category careers,
-- through the request governor (LlmAllow). Gate: civcommgate. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][CIVCOMM] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function has(low, list) for _, w in ipairs(list) do if low:find(w, 1, true) then return true end end return false end

local OFFER = { "commission", "join the navy", "join the fleet as an officer", "become an officer", "become a navy officer",
    "an officer's rank", "officer's commission", "enlist in the navy", "serve in the navy", "sign on with the navy" }
local NOT_OFFER = { "don't want you in the navy", "no commission for you", "never commission", "decommission", "commissioned a ship",
    "commission a ship", "commission ships", "commission warships", "commission a warship", "commission the" }
-- pure: does the commander's line offer this pilot a commission? -> true/false
function A.CivCommissionAsk(text)
    local low = " " .. s(text):lower():gsub("%s+", " ") .. " "
    if not has(low, OFFER) or has(low, NOT_OFFER) then return false end
    return true
end

local function tokOf(ctx)
    local sd = s(type(ctx) == "table" and (ctx.seed or ctx.npc_seed) or "")
    if sd == "" then return "" end
    return "npc" .. sd:gsub("%-", "m")
end
-- is this an own civilian pilot the offer can reach? -> token or nil
local function civilianPilot(ctx)
    if type(ctx) ~= "table" or not (A.NpcIsOwned and A.NpcIsOwned(ctx)) then return nil end
    if not (A.CorpsCivServeMode and A.CorpsCivServeMode() == 3) then return nil end
    local tok = tokOf(ctx)
    if tok == "" then return nil end
    -- the census row when there is one (it knows a hull that commands warships is never civilian); right after a load, before
    -- the census has run, the live conversation's own purpose (live 882: 42 s after /reloadui the offer went unread)
    local known = A.CorpsRowByToken and A.CorpsRowByToken(tok)
    local civ
    if known then civ = A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok)
    else civ = A.RankCivilianForContext and A.RankCivilianForContext(ctx) end
    if not civ then return nil end
    return tok
end

-- the pilot's turn note (aic_providers.lua, beside the rank block): what is offered, and that their own answer decides
function A.CivCommissionPromptNote(ctx, text)
    if not A.CivCommissionAsk(text) or not civilianPilot(ctx) then return "" end
    return "\n\nTHE COMMANDER IS OFFERING YOU A COMMISSION IN THE NAVY. You fly for him as civilian crew: no rank, no place in the navy's"
        .. " chain, none of its duties. A commission makes you a Lieutenant - navy orders, postings, its discipline and its honours."
        .. " Answer as yourself, from who you are and what you want: accept, decline, or ask for time. Your own answer decides it;"
        .. " do not say it is done or refused by anyone but you."
end

-- pure: the reader's JSON -> "accept" | "decline" | "undecided" | nil
A.CIVCOMM_READ = {
    tag = "CIVCOMM",
    fields = { "answer", "choice", "decision" },
    choices = { accept = true, decline = true, undecided = true },
    synonyms = {
        accepted = "accept", yes = "accept", agree = "accept", agreed = "accept",
        declined = "decline", refuse = "decline", refused = "decline", reject = "decline", rejected = "decline",
        defer = "undecided", wait = "undecided", unsure = "undecided", hesitant = "undecided", pending = "undecided",
    },
}
function A.CivCommissionVerdict(obj)
    if type(obj) ~= "table" then return nil end
    local rawA = obj.answer or obj.choice or obj.decision
    if A.NormalizeChoice then
        return A.NormalizeChoice(rawA, A.CIVCOMM_READ.choices, A.CIVCOMM_READ.synonyms)
    end
    local a = s(rawA):lower()
    if a == "accept" or a == "decline" or a == "undecided" then return a end
    return nil
end

-- the accepted commission, written once -> ok, why
function A.CivCommissionGrant(tok, name)
    local st = A._corps
    if type(st) ~= "table" or not A.RankSet then return false, "the Officer Corps is not loaded yet" end
    if not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok)) then return false, "not civilian crew" end
    local reg = A._rankRegistry
    local v0 = (type(reg) == "table" and type(reg[tok]) == "table" and tonumber(reg[tok].v)) or 0
    local gs = (A.GameSeconds and A.GameSeconds()) or 0
    return A.RankSet({ kind = "commission", tok = tok, name = s(name), to = "lieutenant", by = "the Commander", how = "commission accepted",
        reason = "took the commission the Commander offered", decision = "civcommission:" .. tok .. ":" .. tostring(v0) .. ":" .. tostring(gs),
        v0 = v0, st = st })
end

-- after the reply (aic_uix.lua): offer + the pilot's own words -> the background read, then the outcome
A._civcommBusy = A._civcommBusy or {}
function A.CivCommissionNote(token, ctx, text, reply)
    if not A.CivCommissionAsk(text) then return nil end
    local tok = civilianPilot(ctx)
    if not tok or s(reply) == "" or A._civcommBusy[tok] then return nil end
    if not (A.LlmAllow and A.SendDirect) then return nil end
    local ticket = A.LlmAllow("careers", { what = tok, max_tokens = 80 })
    if not ticket or ticket.held then log("CIVCOMM " .. tok .. ": read held - nothing changes"); return false end
    A._civcommBusy[tok] = true
    local name = s(ctx.target)
    local sys = "You read one exchange and report what the pilot decided. The Commander offered the pilot a commission as a navy officer."
        .. " Judge ONLY the pilot's own reply: did the pilot accept the commission, decline it, or not decide (asks for time, deflects,"
        .. " or does not answer)? Return a JSON object: {\"answer\": \"accept\" | \"decline\" | \"undecided\"}."
    local user = "Commander: " .. s(text):sub(1, 400) .. "\nPilot (" .. name .. "): " .. s(reply):sub(1, 700)
    local sent = pcall(A.SendDirect, { { role = "system", content = sys }, { role = "user", content = user } },
        { bg = true, cat = "careers", ticket = ticket, max_tokens = 80, response_format = { type = "json_object" } },
        function(ok, raw, _, err)
            A._civcommBusy[tok] = nil
            if (A.LlmHeld and A.LlmHeld(err)) or not ok then log("CIVCOMM " .. tok .. ": no read - nothing changes"); return end
            local v
            if A.ReadChoice then
                local rc = A.ReadChoice(raw, A.CIVCOMM_READ)
                v = rc and rc.choice or nil
            else
                v = A.CivCommissionVerdict(A.DecodeJsonObject and A.DecodeJsonObject(raw))
            end
            A.CivCommissionApply(tok, name, v)
        end)
    if not sent then
        A._civcommBusy[tok] = nil
        if A.LlmRelease then A.LlmRelease(ticket) end
        return false
    end
    return true
end
-- the read answers AFTER his reply is on screen: the record goes straight under it in his open chat (live 881: the shared
-- record queue waits for the NEXT reply, so the line would have landed a turn late); a closed chat keeps it for the next one
local function recordNow(name, text)
    local tmg = rawget(_G, "X4_Terminal_Menu")
    if tmg and tmg.currentContext and s(tmg.currentContext.target) == s(name) then
        tmg.history = tmg.history or {}
        table.insert(tmg.history, { role = "assistant", err = true, text = text })
        if tmg.active and tmg.display then pcall(tmg.display) end
        local cm = rawget(_G, "AIC_Comm_Menu")
        if cm and cm.active and cm.refresh then pcall(cm.refresh) end
        return true
    end
    return A.ChanRecordAfterReply and A.ChanRecordAfterReply(name, text) or false
end
-- the outcome of the read (pure-ish, the gate drives it) -> true when commissioned
function A.CivCommissionApply(tok, name, verdict)
    local who = (s(name) ~= "") and s(name) or "The pilot"
    if verdict == "accept" then
        local ok, why = A.CivCommissionGrant(tok, name)
        if ok then
            local body = who .. " took the commission you offered and serves in the navy as a Lieutenant."
            recordNow(name, "[Commissioned: " .. body .. "]")
            if not (A.VoicePersonnel and A.VoicePersonnel("FLEET PERSONNEL - Commission accepted", body, "normal", "")) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = "FLEET PERSONNEL - Commission accepted", body = body, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
            end
            log("CIVCOMM " .. tok .. ": accepted - commissioned Lieutenant")
            return true
        end
        recordNow(name, "[No commission recorded: " .. s(why) .. ".]")   -- live 883: he said yes and nothing happened - the record says so
        log("CIVCOMM " .. tok .. ": accepted, but not commissioned: " .. s(why))
        return false
    elseif verdict == "decline" then
        recordNow(name, "[" .. who .. " declined the commission and stays civilian crew.]")
        log("CIVCOMM " .. tok .. ": declined - stays civilian crew")
    else
        log("CIVCOMM " .. tok .. ": " .. s(verdict or "no clear answer") .. " - nothing changes")
    end
    return false
end

log("aic_civcommission.lua loaded")
