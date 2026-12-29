-- aic_mode_plans.lua - #912 M1 (SPEC-416 v2 s11, contract 3 "modes covered"): THE PLAN REVIEW, COMPILED. A commander's review of
-- his own standing plan (aic_uix.lua onPlanReview, the "AIChat.planreview" event) was 36% of every prompt token live (2026-10-28:
-- 176 calls x 3,907 tokens) and built inline. Its build is moved here VERBATIM - one provider per piece, generated from the
-- original lines - and the compiler (aic_compiler.lua CompileDecisionEnvironment) runs it: the officer's context (#489 RoleRAG)
-- is the plan's fetch, made first; then every piece in its old order. onPlanReview keeps the transport. The gate: every census
-- fixture byte for byte against the pre-migration baseline (tools/plangate_test.py, tools/plan_baseline.json from 644bebd).
-- Its own file: aic_uix.lua is past the editor limit.
-- CODEX F2 later correction: idle/end/duration are not objective receipts; scoped native facts precede async recall.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(msg) if DebugError then DebugError("[AICHAT][UIX] " .. tostring(msg)) end end   -- the review's lines, as before

local function reg(id, section, authority, why)
    local ok, err = A.RegisterProvider({ id = id, mode = "plans", section = section, authority = authority,
        owner = "aic_uix onPlanReview #489", sig = false, why = why })
    if not ok then log("PLANS REGISTRY " .. tostring(err)) end
end

reg("plans.identity", "B", "minted", "a piece of the plan review, verbatim")
reg("plans.plan", "D", "ledger", "a piece of the plan review, verbatim")
reg("plans.request", "D", "ledger", "a piece of the plan review, verbatim")
reg("plans.situation", "C", "engine", "a piece of the plan review, verbatim")
reg("plans.sectorroles", "C", "engine", "GEMINI SECTOR-ROLES-1: sector roles and role-aware doctrine map")
reg("plans.force", "C", "engine", "a piece of the plan review, verbatim")
reg("plans.friendly", "C", "engine", "a piece of the plan review, verbatim")
reg("plans.outcomes", "C", "history", "a piece of the plan review, verbatim")
reg("plans.execution", "C", "engine", "CODEX F2: actual scoped execution records, not phase-success receipts")
reg("plans.verdict", "C", "engine", "a piece of the plan review, verbatim")
reg("plans.factcheck", "A", "rules", "a piece of the plan review, verbatim")
reg("plans.timelimit", "D", "ledger", "a piece of the plan review, verbatim")
reg("plans.decide", "A", "rules", "a piece of the plan review, verbatim")
reg("plans.phase", "D", "ledger", "a piece of the plan review, verbatim")
reg("plans.shipfacts", "C", "engine", "a piece of the plan review, verbatim")
reg("plans.ccir", "F", "observed", "a piece of the plan review, verbatim")
reg("plans.stale", "D", "ledger", "a piece of the plan review, verbatim")
reg("plans.object", "D", "ledger", "a piece of the plan review, verbatim")
reg("plans.output", "I", "rules", "a piece of the plan review, verbatim")
reg("plans.verbs", "G", "rules", "a piece of the plan review, verbatim")
reg("plans.spend", "H", "rules", "a piece of the plan review, verbatim")
reg("plans.emit", "H", "rules", "a piece of the plan review, verbatim")
reg("plans.officer", "B", "observed", "who he is: rank, doctrine, his memories (#489 OfficerContext)")
reg("plans.confidence", "E", "observed", "how sure he is under fire (#745 ConfBlockFor)")

-- DEC-234. A review is a new model conversation. Keep each decision's rules, mission and
-- current authority in the prompt. Only an answered review can establish a comparison.
A.PLAN_REVIEW_BRIEFING = A.PLAN_REVIEW_BRIEFING or 1
local reviewed = {}

local function startComparison(T)
    local f = T.f
    local seed = tostring(f.cmdrseed or "")
    if A.PLAN_REVIEW_BRIEFING == 0 then
        reviewed = {}
        T.fullReason = "FULL BRIEFING setting"
        return
    end
    local priorIndex, prior
    for i, entry in ipairs(reviewed) do
        if entry.id == T.cmdid then priorIndex, prior = i, entry; break end
    end
    local now = GetCurTime and GetCurTime()
    if not seed:match("^%-?%d+$") or type(now) ~= "number" then
        T.fullReason = "captain or clock unavailable"
        if priorIndex then table.remove(reviewed, priorIndex) end
        return
    end
    local current = { id = T.cmdid, seed = seed, plan = f.plan, mission = f.mt, rows = {}, ids = {} }
    for _, row in ipairs(A.FleetManifest({ fleet = f.roster })) do
        local id = row:match("^(%u%u%u%-%d%d%d)%s")
        if not id or current.rows[id] or #current.ids >= 128 then
            T.fullReason = "roster cannot be compared"
            if priorIndex then table.remove(reviewed, priorIndex) end
            return
        end
        current.rows[id] = row
        current.ids[#current.ids + 1] = id
    end
    current.time = now
    -- These are native inputs, not dialogue. A new order, loss warning, receipt or contact
    -- restores all relevant recall. Time-since-receipt markers alone don't change its content.
    current.facts = {}
    for k, v in pairs(f) do
        if k ~= "outage" and k ~= "mage" then current.facts[k] = v end
    end
    T.reviewSnapshot = current
    if not prior then T.fullReason = "no answered review"; return end
    if T.fresh then T.fullReason = "fresh assignment"
    elseif prior.seed ~= seed then T.fullReason = "captain changed"
    elseif prior.mission ~= f.mt then T.fullReason = "mandate changed"
    elseif now < prior.time then T.fullReason = "clock moved backwards"
    elseif f.plan ~= prior.plan and f.plan ~= prior.submittedPlan then T.fullReason = "plan changed"
    else T.priorReview = prior; return end
    table.remove(reviewed, priorIndex)
end

function A.PlanReviewAnswered(snapshot, answer)
    if not snapshot or A.PLAN_REVIEW_BRIEFING == 0 or type(answer) ~= "table"
        or type(answer.orders) ~= "table" or (type(answer.changed) ~= "boolean"
        and answer.changed ~= "true" and answer.changed ~= "false") then return end
    for i, prior in ipairs(reviewed) do
        if prior.id == snapshot.id then table.remove(reviewed, i); break end
    end
    if #reviewed >= 64 then table.remove(reviewed, 1) end
    reviewed[#reviewed + 1] = snapshot
end

local function rosterChanges(T)
    local current, prior = T.reviewSnapshot, T.priorReview
    local changes, unchanged, missing = {}, {}, {}
    local sameOrders, orderOfGroups = {}, {}
    for _, id in ipairs(current.ids) do
        local row = current.rows[id]
        if row == prior.rows[id] then
            -- Ships with identical live orders, restrictions and loadouts can share that text.
            local ship, orders = row:match("^(.-)%s+(order=.+)$")
            if orders then
                if not sameOrders[orders] then
                    sameOrders[orders] = {}
                    orderOfGroups[#orderOfGroups + 1] = orders
                end
                local ships = sameOrders[orders]
                ships[#ships + 1] = ship
            else
                unchanged[#unchanged + 1] = row
            end
        else
            changes[#changes + 1] = row
        end
    end
    for _, id in ipairs(prior.ids) do
        if not current.rows[id] then missing[#missing + 1] = id end
    end
    for _, orders in ipairs(orderOfGroups) do
        unchanged[#unchanged + 1] = table.concat(sameOrders[orders], ", ") .. " " .. orders
    end
    local lines = { "\n\nSINCE YOUR LAST REVIEW (current roster):" }
    if #changes > 0 then lines[#lines + 1] = "New or changed: " .. table.concat(changes, "; ") end
    if #missing > 0 then lines[#lines + 1] = "No longer listed: " .. table.concat(missing, ", ") .. " (cause unconfirmed)." end
    -- Spend the old roster allowance on changed rows first. Never cut a changed ship
    -- or its order in half to make room for a repeated manifest.
    local room = 1400 - #table.concat(lines, "\n")
    local shown = 0
    for i, row in ipairs(unchanged) do
        if #row + 2 > room then break end
        room = room - #row - 2
        shown = i
    end
    if shown > 0 then lines[#lines + 1] = "Unchanged: " .. table.concat(unchanged, "; ", 1, shown) end
    if shown < #unchanged then lines[#lines + 1] = "Additional unchanged roster entries omitted." end
    if #current.ids == 0 then lines[#lines + 1] = "No formation ships listed." end
    return table.concat(lines, "\n")
end

-- GEMINI TRIM-815: compact repeated static naval-manual essays on changes-only reviews while
-- keeping every live fact, ship ID, weapon readout, authority rule, loss, failure and schema.
local function replaceLiteral(text, needle, repl)
    if type(text) ~= "string" or type(needle) ~= "string" or needle == "" then return text end
    local a, b = text:find(needle, 1, true)
    if not a then return text end
    return text:sub(1, a - 1) .. repl .. text:sub(b + 1)
end

local function compactArmament(s)
    if type(s) ~= "string" or s == "" then return s end
    local cut = s:find("READINESS COVERAGE:", 1, true)
    if not cut then return s end
    return s:sub(1, cut - 1)
        .. "READINESS: use only observed weapons above; unchecked areas stay unknown; speak in-world without game-mechanics terms."
end

local function compactConfidence(s)
    if type(s) ~= "string" or s == "" then return s end
    local cut = s:find("IF AN ORDER CANNOT BE CARRIED OUT AS GIVEN", 1, true)
    if not cut then return s end
    return s:sub(1, cut - 1) .. "If blocked, state the obstacle and practical alternatives with your actual ships."
end

local DOC_RECALL_HEAD = " DOCTRINE (from the fleet's standing orders, relevant to what was just said): "
local RECENT_CONV_HEAD = "YOUR RECENT CONVERSATION WITH THE PLAYER (what was ordered and what you promised): "

local function findDocRecall(text, seed)
    if type(text) ~= "string" then return nil end
    local docAt = text:find(DOC_RECALL_HEAD, 1, true)
    if not docAt then return nil end
    local docEnd = #text + 1
    local rl = (seed and AI_Influence.ReinfLineFor) and AI_Influence.ReinfLineFor(seed) or ""
    local stops = {
        "WHAT YOU REMEMBER THAT BEARS ON THIS (your own memories): ",
        RECENT_CONV_HEAD,
        " THE CODE",
    }
    if type(rl) == "string" and rl ~= "" then stops[#stops + 1] = rl end
    for _, marker in ipairs(stops) do
        local pos = text:find(marker, docAt + #DOC_RECALL_HEAD, true)
        if pos and pos < docEnd then docEnd = pos end
    end
    return docAt, docEnd, text:sub(docAt, docEnd - 1):gsub("%s+$", "")
end

local function compactOfficer(text, snapshot, prior, seed)
    if type(text) ~= "string" or text == "" then return text end
    local out = text
    local core = AI_Influence.DoctrineCoreText and AI_Influence.DoctrineCoreText()
    if type(core) == "string" and #core > 300 then
        out = replaceLiteral(out, core,
            " STANDING ORDERS FOR ALL OFFICERS: The player holds FULL COMMAND. Act only within your rank authority,"
            .. " leave PLAYER-TASKED ships alone, never spend credits without approval, and advance or claim completion only on observed results.")
    end
    -- Trim repeated middle rank paragraphs (AUTHORITY / RESPONSIBLE FOR) while keeping title, COMMAND AUTHORITY, and NEEDS APPROVAL.
    local authAt = out:find(" AUTHORITY - may on their own initiative:", 1, true)
    local needsAt = authAt and out:find(" NEEDS APPROVAL FROM ABOVE FOR:", authAt, true)
    if authAt and needsAt and needsAt > authAt then
        out = out:sub(1, authAt - 1) .. out:sub(needsAt)
    end
    -- Omit repeated relevant-doctrine handbook lecture when identical to the prior answered review.
    local docAt, docEnd, docSeg = findDocRecall(out, seed)
    if docAt then
        if snapshot then snapshot.docRecall = docSeg end
        if prior and prior.docRecall == docSeg then
            local head, tail = out:sub(1, docAt - 1), out:sub(docEnd)
            local sep = (tail ~= "" and not head:match("%s$") and not tail:match("^%s")) and " " or ""
            out = head .. sep .. tail
        end
    end
    -- Compact unchanged recent conversation block; restore verbatim whenever card.turns changes.
    local convAt = out:find(RECENT_CONV_HEAD, 1, true)
    if convAt then
        local convSeg = out:sub(convAt)
        if snapshot then snapshot.recentConv = convSeg end
        if prior and prior.recentConv == convSeg then
            out = out:sub(1, convAt - 1) .. "YOUR RECENT CONVERSATION WITH THE PLAYER: unchanged since last review."
        end
    end
    return out
end

local R = {}
R["plans.identity"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
    if T.priorReview and not fresh then
        return "You are " .. who .. ", reviewing your own standing plan. Nobody is speaking to you; this is your own judgement."
            .. " Act only within your own command; claim work started or completed only from real results; no officer places shipbuilding orders."
    end
    local s = "You are " .. who
        .. (fresh and (", and you have just received an OPERATION ORDER from your superior officer "
                .. tostring(f.from or "") .. " aboard the " .. tostring(f.fromship or "flagship")
                .. ". Analyse it as doctrine teaches - your specified and implied tasks - then give YOUR OWN orders"
                .. " to the ships under you NOW: every ship that should be working gets a task. You report to "
                .. reportTo .. ".") or "")
        .. ", reviewing your own standing plan. Nobody is speaking to you; this is your own judgement."
    if A.PostActionScope then s = s .. A.PostActionScope("captain") end
    return s
end
R["plans.plan"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = "\n\nYOUR PLAN: " .. tostring(f.plan)
    if s == "" then return nil end
    return s
end
R["plans.request"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        -- #672 a request he (or his superior) accepted for him: secondary to his standing orders, never over the player's
        local s = ((f.req and f.req ~= "") and ("\n\nACCEPTED REQUEST - a secondary task taken on from a civil governor's security request: "
            .. tostring(f.req) .. ". Fit it around your plan above: your standing orders come first, and a ship marked"
            .. " PLAYER-TASKED is never pulled for it.") or "")
    if s == "" then return nil end
    return s
end
R["plans.situation"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = "\n\nSITUATION RIGHT NOW: sector " .. tostring(f.sector or "?")
        .. "; " .. tostring(f.hostn or "0") .. " hostile ship(s) present"
        .. "; your hull " .. tostring(f.hull or "100") .. "%"
        .. "; " .. tostring(f.fleet or "0") .. ((AI_Influence.AuthChainUnder and #AI_Influence.AuthChainUnder(T.ctx) > 0)
            and " ship(s) in your own formation; corps officers below also answer to you." or " ship(s) under your command.")
    -- CLAUDE (Codex paused) 568 LOSS-ARC-1 beat 3: where ships of ours were lost lately ("" with none, so the text is the old one)
    if AI_Influence.LossWarnNow then s = s .. AI_Influence.LossWarnNow(tostring(f.sector or "")) end
    if T.reviewSnapshot then T.reviewSnapshot.situation = s end
    if s == "" then return nil end
    return s
end
R["plans.force"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        -- #487 THE BANNERLORD SHAPE. #481/#482 told the officer how many ships were idle, then which, and he
        -- still answered "nothing to do" three reviews running. Bannerlord's kingdom-statement prompt
        -- (KingdomStatementGenerator) puts a "CURRENT MILITARY STATE" section built from live data, says it
        -- shows the ACTUAL situation RIGHT NOW, converts the numbers into a plain SITUATION verdict, and ends
        -- "Acknowledge reality." Facts, a verdict computed from them, then the decision - in that order.
        local s = "\n\n### YOUR FORCE RIGHT NOW (engine data - this overrides anything you remember) ###\n"
        -- CLAUDE (Codex paused) 575 (live 574: "Unable to post picket - no ships under my command" from a captain with his own
        -- ship and an officer under him): with no roster the head line is a verdict from the facts (aic_mandate.lua)
        -- CLAUDE build 1032 (#187 PROMPT-DIET-1): the roster's raw LOADOUT{macro#n#n,...} strings are left out of what the officer
        -- reads - WEAPON READINESS below (built from the full roster) names the same equipment in words - so the 1,400-character
        -- roster holds ships, not macro ids (live: two fighters' loadouts took ~300 characters of it)
        .. ((f.roster and f.roster ~= "") and tostring(f.roster):gsub(" ?LOADOUT{[^}]*}", ""):sub(1, 1400)
            or (AI_Influence.NoRosterVerdict and AI_Influence.NoRosterVerdict(f.self and f.self ~= "",
                (AI_Influence.AuthChainUnder and #AI_Influence.AuthChainUnder(T.ctx)) or 0) or "(no ships listed)"))
    if T.priorReview then
        if #T.reviewSnapshot.ids == 0 then
            s = s .. rosterChanges(T)   -- preserve the own-ship and corps authority verdict above
        else
            s = rosterChanges(T)
        end
    end
    s = s .. ((f.self and f.self ~= "") and ("\nYOUR OWN SHIP " .. tostring(f.cmdid or "") .. " " .. tostring(f.ship or "")
            .. ": order=" .. tostring(f.self) .. (selfIdle and " - no current task is shown; judge whether your position and standing"
            .. " behaviour meet the plan before issuing yourself another order." or "")) or "")
    if AI_Influence.ArmamentPromptBlock then
        local arm = AI_Influence.ArmamentPromptBlock({armament=f.armament,fleet=f.roster})
        -- build 1034 (#187): every review reads the compact form (it answers in orders; the long readiness-report guidance is for
        -- conversations) - first reviews used to carry ~730 tokens of it
        s = s .. compactArmament(arm)
    end
    -- CODEX AUTH-AC: the review and the conversation use the same scoped chain.
    if AI_Influence.AuthChainBlock then s = s .. AI_Influence.AuthChainBlock(T.ctx) end
    if AI_Influence.AuthChainNote then s = s .. AI_Influence.AuthChainNote(T.ctx) end
    if AI_Influence.OrderPriorityBlock then s = s .. AI_Influence.OrderPriorityBlock(T.ctx) end
    if s == "" then return nil end
    return s
end
R["plans.friendly"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        -- #502 SMESC "friendly forces": live, FPC-046 was ordered to escort "our miners" that were not in its
        -- roster, could not name one, and held at the station instead.
        local s = ((f.friendly and f.friendly ~= "") and ((T.priorReview
            and "\n\nFRIENDLY FORCES (escort target only): "
            or "\n\nFRIENDLY FORCES (your superior's ships - NOT yours to order; you may protect them: verb \"escort\" with \"target\" = the ship's ID):\n")
            .. tostring(f.friendly):sub(1, 900)) or "")
    if s == "" then return nil end
    return s
end
R["plans.outcomes"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = AI_Influence.OutcomeBlock(f.outc, f.outage)   -- build 1035 bench: the short receipts line left the officer giving no orders 3/4 (full rule 4/4) - plan reviews keep the full rule
    if s == "" then return nil end
    if T.priorReview and T.priorReview.facts and f.outc == T.priorReview.facts.outc
       and not s:find("NOT DONE", 1, true) and not s:find("REFUSED", 1, true) and not s:find("FAILED", 1, true) then
        return "\n\nYOUR LAST ORDERS: unchanged since last review."
    end
    return s
end
R["plans.verdict"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = "\nSITUATION: " .. ((tonumber(f.idle) or 0) > 0
            and (tostring(f.idle) .. " of " .. tostring(f.fleet or "?") .. " ships are IDLE - no current task is shown."
                .. " This does not establish arrival, success or failure of their assigned objective.")
            or "every ship has a task.")
    if AI_Influence.AuthChainUnder and #AI_Influence.AuthChainUnder(T.ctx) > 0 then
        if (tonumber(f.fleet) or 0) == 0 then s = "\nSITUATION: no ships are assigned to your own formation." end
        s = s .. " This counts only your own formation; judge your corps officers separately from the corps roster above."
    end
    if s == "" then return nil end
    return s
end
R["plans.execution"] = function(T)
    if not T.executionFacts or T.executionFacts=="" then return nil end
    return "\n\nOBSERVED ORDER EXECUTION (only the recorded ships and periods below; these may predate this phase):"
        .. T.executionFacts
end
R["plans.factcheck"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
    if T.priorReview then
        return "\nFACT CHECK: compare the active phase against observed reality above. IDLE or an ended order does not prove completion."
            .. " Leave PLAYER-TASKED ships alone; respect time limits. "
            .. ((T.ctx and T.ctx._reviewPriority and AI_Influence.OrderPriorityMode and AI_Influence.OrderPriorityMode()==1)
                and "Do not repeat current orders; replace an EARLIER DIRECT TASK only when needed without overriding ORDER-CONFLICT."
                or "Do not thrash busy ships; task an idle ship only when the objective calls for it.")
    end
        local s = "\nFACT CHECK first: compare the active phase of your plan with the force above. Acknowledge"
        .. " reality. IDLE means no current task is shown; it does not establish arrival, time on task or objective completion."
        .. " A default hold or screen may still satisfy your orders. Check the active phase's done condition against observations."
        .. " If an attempt failed, judge whether to retry, adapt within your authority, seek clarification or hold; a failed attempt"
        .. " does not become complete merely because its order ended. Respect explicit time limits. A ship marked PLAYER-TASKED is carrying the player's"
        .. " own orders - leave it alone. "
        .. ((T.ctx and T.ctx._reviewPriority and AI_Influence.OrderPriorityMode and AI_Influence.OrderPriorityMode()==1)
            and "Repeating this mission's current order is thrashing. A proven EARLIER DIRECT TASK may instead need replacement for your newer mission; this does not authorize ignoring an ORDER-CONFLICT. Giving"
            or "Re-issuing to a BUSY ship is thrashing; giving")
        .. " an idle ship a task is justified only when the actual objective calls for it."
    if s == "" then return nil end
    return s
end
R["plans.timelimit"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        -- #579 GH #25 a time-bound mandate says so, from its own words
        local mins = (AI_Influence.ReviewTaskMinutes and AI_Influence.ReviewTaskMinutes(T.ctx))
            or (AI_Influence.MandateMinutes and AI_Influence.MandateMinutes(f.plan))
        local s = (mins and ("\nTIME LIMIT in your orders: " .. mins .. " minutes - give each task"
                 .. " \"until\": " .. mins .. ". That bound can end an order; it does not by itself prove the objective or active phase complete."
                 .. " Do not restart a bounded task merely because the ship is now idle.") or "")
    if s == "" then return nil end
    return s
end
R["plans.decide"] = function(T)
    if T.priorReview then
        return "\nJudge the active phase and any newly triggered or obsolete branch. Advance only on observed completion; activate the next phase when due."
    end
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = "\n\nDecide, as the officer in command: which phase are you on now, is the ACTIVE phase"
        .. " complete, is any phase or branch NO LONGER RELEVANT, and has a branch triggered?"
        .. " Advance a phase only when the world actually says the current one is done - not because time"
        .. " has passed. If a phase is complete, mark it and make the NEXT one active."
    if s == "" then return nil end
    return s
end
R["plans.phase"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = (function()
                local _n, _dw = AI_Influence.ActiveDoneWhen(f.plan)
                -- #819 a phase that waits on the commander's word is not yours to start
                if not _n and tostring(f.plan or ""):find("[awaiting]", 1, true) then
                    return "\n\nTHE NEXT PHASE WAITS FOR YOUR COMMANDER'S SIGNAL. It has not been given. Do NOT start it and emit no"
                        .. " orders for it; hold as you are (changed false, orders empty) until he gives the word."
                end
                if not _n then return "" end
                return "\n\nTHE ACTIVE PHASE IS PHASE " .. _n .. ". IT IS DONE WHEN: " .. tostring(_dw or "(no condition written)")
                    .. ". Judged ONLY from the force and situation above, is that true NOW? Answer it in \"phase_done\"."
            end)()
    -- CODEX DEC98: only an explicitly typed native record has this condition snapshot.
    if f.opphase ~= nil then
        local state = tostring(f.opstate or "")
        s = s .. "\n\nRECORDED PHASE CONDITION: " .. (state == "1" and "MET at this observation"
            or (state == "0" and "NOT MET" or "UNKNOWN - current evidence is unavailable or unsupported"))
            .. ". A later dependent phase cannot start on a claim alone. Keep its orders pending when the"
            .. " condition is not confirmed. You may adapt tasks in the current phase. The engine rechecks"
            .. " the actual condition before accepting a transition; this does not certify the wider operation."
        local pending, finished, other, limited = tostring(f.opreceipts or ""):match("^(%d+),(%d+),(%d+),([01])$")
        if pending and tonumber(pending) + tonumber(finished) + tonumber(other) <= 64 then
            s = s .. "\nOrders recorded for this phase: " .. pending .. " awaiting a known outcome, "
                .. finished .. " reached their end, " .. other .. " interrupted or outcome uncertain."
                .. (limited == "1" and " This record holds only part of the phase's orders." or "")
                .. " An order reaching its end does not establish that the objective was achieved."
        end
        local tasks = {}
        for task, ship, verb, status in tostring(f.optasks or ""):gmatch(
                "([1-8]:[a-z][a-z0-9_-]*),([A-Z]+%-%d+),([a-z_]+),([A-Z]+);") do
            tasks[#tasks + 1] = task .. " / " .. ship .. " / " .. verb .. " / " .. status
        end
        if #tasks > 0 then
            s = s .. "\nDeclared phase tasks (task key / ship / order / state): " .. table.concat(tasks, "; ")
                .. ". To issue one, put its exact task key in the order's \"task\" field."
                .. " Issue it only if UNASSIGNED and in the phase you are carrying out."
                .. " The next phase's task can accompany a valid advance when the current condition is MET."
                .. " Report an interrupted or uncertain task before asking to revise it."
        end
    end
    if s == "" then return nil end
    return s
end
R["plans.shipfacts"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
    if not (AI_Influence.PlanShipFacts and AI_Influence.OwnShipList) then return nil end
    local list = AI_Influence.OwnShipList()
    local own = (function() local ids = {} for _, l in ipairs(AI_Influence.FleetManifest({ fleet = f.roster })) do local i = l:match("^%s*(%u%u%u%-%d+)") if i then ids[#ids + 1] = i end end return ids end)()   -- #819d
    -- CLAUDE (Codex paused) 563, live 562: the corps chain is asked FIRST (the conversation has done so since 558). A ship the chain
    -- seats under him was listed below as "not under your command" and the Commodore answered "our assets cannot execute the recall".
    local chain = ""
    if AI_Influence.ChainNamedShips and AI_Influence.AuthChainUnder and AI_Influence.AuthChainBelow and type(T.ctx) == "table" then
        local under = AI_Influence.AuthChainUnder(T.ctx)
        if #under > 0 then
            local ids
            chain, ids = AI_Influence.ChainNamedShips(f.plan, list, under, AI_Influence.AuthChainBelow(T.ctx), "plan")
            for _, i in ipairs(ids or {}) do own[#own + 1] = i end
        end
    end
    local s = chain .. AI_Influence.PlanShipFacts(f.plan, list, own)
    if s == "" then return nil end
    return s
end
R["plans.ccir"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = (AI_Influence.CcirBlock and AI_Influence.CcirBlock(f.ccir) or "")   -- #540 what he asked to know, and what was observed
    if s == "" then return nil end
    return s
end
R["plans.stale"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = (AI_Influence.StaleBlock and AI_Influence.StaleBlock(f.mage) or "")   -- #547 an old mission is questioned
    if s == "" then return nil end
    return s
end
R["plans.object"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = (AI_Influence.ObjectBlock and AI_Influence.ObjectBlock(f.fresh) or "")   -- #548 a new mission may be argued with
    if s == "" then return nil end
    return s
end
R["plans.output"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        -- CLAUDE build 1029 (#187 PROMPT-DIET-1, Player2 bench: -26% reply tokens, -28% latency, same orders): the plan comes back
        -- only when he rewrites it (an empty plan keeps the standing one - the apply path already skips it), and unused order
        -- fields may be left out (every order field is read with a default)
        local s = "\n\nReply ONLY with JSON, no prose. Leave out any order field you do not use:"
        .. '\n{"say":"<one short line, what you are doing and why>","changed":true|false,"phase_done":true|false,'
        .. '"ccir":{"sector":"<exact sector name>","why":"<one line>"} (OPTIONAL - only to ask for intelligence you lack),'
        .. '"stale":"<empty, or one sentence: why your mission no longer fits>","object":"<empty, or one sentence: your objection to a NEW mission>",'
        .. '"plan":"<ONLY if you rewrite the plan: the FULL updated plan text in the SAME format; otherwise an empty string>",'
        .. '"orders":[{"verb":"...","who":"<all|a type like fighters|omit for yourself>",'
        .. '"sector":"<name>","target":"<station, or for escort the ID of the protected ship>","ware":"<kind>","count":<n>,"radius":<km - ONLY to hold a point; omit for a sector patrol>,'
        .. '"group":"<Alpha..Kappa>","role":"<screen|bomber|attack|hold|defence|mining>","text":"<delegate only: your order to him>"}]}'
    if s == "" then return nil end
    return s
end
R["plans.verbs"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local delBrief = (A.DelegationBrief and A.DelegationBrief()) or ""
        if T.priorReview and delBrief ~= "" then
            delBrief = " Delegation passes a mission for planning (not proof of execution) and shares it with the recipient; spy investigations go through the Directorate."
        end
        local s = "\n\nVerbs: patrol, hold, attack, follow, dock, goto_sector, explore, collect, mine,"
        .. " sell_best, mine_best, automine, form_up, wing, recall, disband,"
        .. " escort (who = your ship, target = the ID of the ship it protects),"
        .. ((A.ReviewDelegationMenu and A.ReviewDelegationMenu(f, T.ctx)) or "") -- CODEX native334: current recipients, not an open mission offer
        .. delBrief -- CODEX investigation admission
    -- CODEX SPEC754: expose the existing supported area order; guidance OFF keeps the old menu.
    if A.CommandAreaGuidanceOn and A.CommandAreaGuidanceOn() then
        s = s .. (T.priorReview
            and " weapons_free / cover (hold a known station or present position and engage hostiles within radius 1-50 km, default 15; sensor contact limits engagement)."
            or (" weapons_free / cover (hold a known point and engage hostiles within radius, holding the line"
            .. " rather than chasing; radius 1-50 km, default 15; target = a known station,"
            .. " or omit target to hold your present position. Cover a gate approach, trade lane or staging point"
            .. " from a suitable position your ship already holds; a gate or ship name is not a supported anchor."
            .. " Sensor contact limits engagement)."))
    end
    -- CODEX DEC98: the existing compiled provider owns this prompt contribution.
    if A.OpMissionMenu then s = s .. A.OpMissionMenu(T.priorReview ~= nil) end
    if s == "" then return nil end
    return s
end
R["plans.spend"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        -- SPEND A (Ken 2026-10-27): officers never spend on their own authority; MD Spend_gate re-checks the mandate
        local s = (AI_Influence.SpendReviewLine and AI_Influence.SpendReviewLine(f.spend)
            or "\nYou never spend the commander's credits on your own authority: report the need in \"say\" - you do not buy.")
    if s == "" then return nil end
    return s
end
R["plans.emit"] = function(T)
    local f, who, fresh, reportTo, selfIdle = T.f, T.who, T.fresh, T.reportTo, T.selfIdle
        local s = "\nEmit orders ONLY for what should start NOW. If nothing has changed, set changed to false and"
        .. " orders to an empty list - re-issuing the same intent thrashes ships that are already doing it."
        .. "\nNEVER emit a conditional step: a branch is watched, not queued."
    if s == "" then return nil end
    return s
end
-- the officer's context, fetched first (the plan's fetch below): "WHO YOU ARE: " and his confidence under fire, as before
R["plans.officer"] = function(T)
    if T.octx == nil then return nil end
    local snapshot, prior = T.reviewSnapshot, T.priorReview
    if snapshot then
        snapshot.recall, snapshot.context = T.recall, T.withoutRecall
        local convAt = T.octx:find(RECENT_CONV_HEAD, 1, true)
        if convAt then snapshot.recentConv = T.octx:sub(convAt) end
        local _, _, docSeg = findDocRecall(T.octx, T.f and T.f.cmdrseed)
        if docSeg then snapshot.docRecall = docSeg end
        if prior then
            local base = T.octx
            if T.withoutRecall and T.withoutRecall == prior.context
                and snapshot.situation == prior.situation and T.recall == prior.recall then
                local same = true
                for key, value in pairs(snapshot.facts) do
                    if prior.facts[key] ~= value then same = false; break end
                end
                if same then
                    for key in pairs(prior.facts) do
                        if snapshot.facts[key] == nil then same = false; break end
                    end
                end
                if same then base = T.withoutRecall end
            end
            return "\n\nWHO YOU ARE: " .. compactOfficer(base, snapshot, prior, T.f and T.f.cmdrseed)
        end
    end
    return "\n\nWHO YOU ARE: " .. T.octx
end
R["plans.confidence"] = function(T)
    if T.octx == nil then return nil end
    local f = T.f
    local s = ((AI_Influence.ConfBlockFor and AI_Influence.ConfTokenOfSeed) and AI_Influence.ConfBlockFor(AI_Influence.ConfTokenOfSeed(f.cmdrseed), f.hull, f.hostn, f.fleet) or "")   -- #745
    if s == "" then return nil end
    return T.priorReview and compactConfidence(s) or s
end
-- GEMINI SECTOR-ROLES-1: nil when empty so plan_baseline.json parity stays byte-for-byte unchanged
R["plans.sectorroles"] = function(T)
    if not (A.SectorRolePlansBlock and T and T.f) then return nil end
    return A.SectorRolePlansBlock(T.f.sector, T.f.plan, T.f.roster)
end
for id, fn in pairs(R) do
    if A.PROVIDERS[id] then A.PROVIDERS[id].render = fn else log("PLANS provider " .. id .. " has a render but is not registered") end
end

local function PR(id, when, why) return { r = id, when = when, why = why } end
local function PS(name, fn) return { s = name, fn = fn } end
local function PM(name, fn) return { m = name, fn = fn } end
A.PLANS = A.PLANS or {}
A.PLANS.plans = {
    PR("plans.identity"), PR("plans.plan"), PR("plans.request"), PR("plans.situation"), PR("plans.sectorroles"), PR("plans.force"),
    PR("plans.friendly"), PR("plans.outcomes"), PR("plans.execution"), PR("plans.verdict"), PR("plans.factcheck"), PR("plans.timelimit"),
    PR("plans.decide"), PR("plans.phase"), PR("plans.shipfacts"), PR("plans.ccir"), PR("plans.stale"),
    PR("plans.object"), PR("plans.output"), PR("plans.verbs"), PR("plans.spend"), PR("plans.emit"),
    PR("plans.officer"), PR("plans.confidence"),
    PS("the review is counted and logged", function(T, turn, sys)
        AI_Influence._reviewCalls = AI_Influence._reviewCalls + 1
        log("PLANREVIEW -> " .. tostring(T.f.ship) .. " (" .. T.cmdid .. ") prompt=" .. #sys
            .. " chars, call #" .. AI_Influence._reviewCalls .. (T.priorReview and " briefing=changes-only"
                or (" briefing=full reason=" .. tostring(T.fullReason))))
    end),
    PM("the request", function(T, sys) return { { role = "system", content = sys } } end),
}
-- #489 RoleRAG: his memories that bear on THIS situation, his rank and the doctrine it touches - fetched before the build
A.PLANS.plans.fetch = {
    { name = "the officer's context (#489 OfficerContext)", fn = function(T, turn, done)
        local f = T.f
        startComparison(T)
        -- CODEX F2: freeze the existing native reader's scoped facts before asynchronous officer recall.
        -- No new history/store/phase identity or model request. Legacy packets retain unknown coverage.
        if f.failwindows~=nil or f.faillimited~=nil then
            local ok,facts=false,nil
            if AI_Influence.OrderFailureReportFacts then ok,facts=pcall(AI_Influence.OrderFailureReportFacts,
                {kind="order",failwindows=f.failwindows,faillimited=f.faillimited}) end
            T.executionFacts=ok and type(facts)=="string" and facts
                or " Scoped ship records are unavailable; do not infer objective success or a cause."
        end
        if f.cmdrseed and f.cmdrseed ~= "" and AI_Influence.OfficerContext then
            local situation = "plan review: " .. tostring(f.idle or "0") .. " idle of " .. tostring(f.fleet or "?")
                .. " ships; " .. tostring(f.plan or ""):sub(1, 300) .. tostring(T.executionFacts or "")
            AI_Influence.OfficerContext(f.cmdrseed, situation, f.fleet, function(octx, _, _, _, recall, withoutRecall)
                T.octx, T.recall, T.withoutRecall = octx, recall, withoutRecall
                done()
            end, "plans")
        else
            done()
        end
    end },
}

local n = 0
for _ in pairs(R) do n = n + 1 end
log("aic_mode_plans.lua loaded (" .. n .. " plan review providers)")
