-- aic_board.lua - #700 BOARDS OF INQUIRY (Research Gate "Boards of inquiry - officers explain failures, incidents and
-- disputed command decisions", category 2). A board sits ONLY on a real record: a friendly-fire incident that mattered
-- (#699 - our own ship hit, a faction's standing fell, or the target was lost) or a fight in which a named commander lost
-- 3+ ships (the SPEC-598 after-action ledger). The evidence packet is frozen with its source id; the officer gives his
-- statement in his own voice; his superior in the corps chain (else the senior officer of the corps, else his own fleet
-- commander) sits as the board and returns ONE finding from a fixed list, with its reason. Evidence, statement and finding
-- are kept apart - later conversations know what happened AND what the board concluded, and he may still disagree.
-- Nothing changes in the engine: "relief recommended" goes to the player, whose decision it is. One hearing per evidence id.
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][BOARD] " .. tostring(m)) end end

A.BOARD = { LOSSES = 3, KEEP = 20 }
A.BOARD_FINDINGS = { "exonerated", "insufficient evidence", "concern noted", "reprimand", "commendation", "doctrine review", "relief recommended" }
A._boardEpoch = (tonumber(A._boardEpoch) or 0) + 1
local epoch = A._boardEpoch
-- CODEX: only the stored ledger survives a module reload. Old callbacks own no new session's finding.
A._boards = { list = {}, done = {}, pending = {}, order = {}, closed = {} }
A._boardQueue, A._boardsHydrated = {}, false
local TOKEN = "aic_boards"
local loading, waiting, unavailable, dirty = false, {}, nil, false
local active = {}
local publications = {}
local function tok(seed) return "npc" .. tostring(seed or ""):gsub("%-", "m") end

-- Original evidence only; runtime callbacks, tickets and persona cards are never serialized.
local function packet(h)
    if type(h) ~= "table" or type(h.id) ~= "string" or h.id == ""
        or type(h.seed) ~= "string" or not h.seed:match("^%-?%d+$") or h.seed == "0"
        or type(h.kind) ~= "string" or h.kind == "" or type(h.evidence) ~= "string" or h.evidence == "" then return nil end
    if h.tries ~= nil and h.tries ~= 0 and h.tries ~= 1 then return nil end
    local p = { id = h.id, seed = h.seed, kind = h.kind, evidence = h.evidence,
        who = tostring(h.who or "an officer"), ship = tostring(h.ship or ""), cmdr = tostring(h.cmdr or "") }
    for _, k in ipairs({ "hour", "tries", "report", "boardName" }) do
        if h[k] ~= nil then
            if (k == "report" or k == "boardName") and type(h[k]) ~= "string" then return nil end
            if k == "hour" and (type(h[k]) ~= "number" or h[k] ~= h[k] or math.abs(h[k]) == math.huge) then return nil end
            p[k] = h[k]
        end
    end
    if h.clearance ~= nil then -- CODEX CL3: typed pointer, never a second clearance/evidence store.
        local r = h.clearance
        if h.kind ~= "clearance review" or type(r) ~= "table" or r.v ~= 1 or type(r.id) ~= "string" or r.id == "" or #r.id > 600
            or type(r.rev) ~= "number" or r.rev < 1 or r.rev ~= math.floor(r.rev) or r.rev == math.huge
            or type(r.tk) ~= "string" or r.tk ~= tok(h.seed) or type(r.reviewer) ~= "string"
            or not r.reviewer:match("^npcm?%d+$") or r.reviewer == r.tk then return nil end
        p.clearance = { v = 1, id = r.id, rev = r.rev, tk = r.tk, reviewer = r.reviewer }
    elseif h.kind == "clearance review" then return nil end
    return p
end
local function array(t)
    if type(t) ~= "table" then return false end
    local n = 0
    for k in pairs(t) do if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then return false end; n = n + 1 end
    return n == #t
end
local function live(h)
    return AI_Influence == A and A._boardEpoch == epoch and A._boards.pending[h.id] == h and not A._boards.done[h.id]
end
local function current(run, phase)
    return live(run.h) and active[run.h.id] == run and run.phase == phase
end
local function publishSaved()
    if dirty or unavailable or AI_Influence ~= A or A._boardEpoch ~= epoch then return end
    local ready = publications; publications = {}
    for _, send in ipairs(ready) do
        local ok, err = pcall(send)
        if not ok then log("saved finding publication failed: " .. tostring(err)) end
    end
end

-- pure: the officer who sits the board on this token -> { token, name } or nil (fail closed: nobody senior, no board)
function A.BoardAuthority(st, token, cmdrSeed)
    if type(st) == "table" and type(st.seat) == "table" and A.CorpsChainOf then
        local c = A.CorpsChainOf(st, token)
        if c and c.superior and c.superior.t ~= token then return { token = c.superior.t, name = c.superior.n } end
        -- no one above him: the most senior OTHER officer seated in the corps (the billet nearest the top)
        local L = A.CorpsLayout and A.CorpsLayout()
        local best, bd
        for id, occ in pairs(st.seat) do
            if occ.t ~= token and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(occ.t)) then
                local d, p = 0, L and L.byId[id] and L.byId[id].parent
                while p do d = d + 1; p = L.byId[p] and L.byId[p].parent end
                if not bd or d < bd or (d == bd and tostring(id) < tostring(best.id)) then best, bd = { id = id, occ = occ }, d end
            end
        end
        if best then return { token = best.occ.t, name = best.occ.n } end
    end
    if cmdrSeed and cmdrSeed ~= "" and tok(cmdrSeed) ~= token and not (A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok(cmdrSeed))) then
        return { token = tok(cmdrSeed), name = nil }
    end
    return nil
end

local BOARD_RESP_CHOICES = { accept = true, share = true, dispute = true }
local BOARD_RESP_SYNONYMS = {
    admit = "accept", admitted = "accept", accepted = "accept", own = "accept",
    shared = "share", partial = "share",
    deny = "dispute", denied = "dispute", contest = "dispute", contested = "dispute", reject = "dispute", disputed = "dispute",
}
local BOARD_FINDING_CHOICES = {}
for _, k in ipairs(A.BOARD_FINDINGS) do BOARD_FINDING_CHOICES[k] = true end
local BOARD_FINDING_SYNONYMS = {
    exonerate = "exonerated", cleared = "exonerated",
    insufficient_evidence = "insufficient evidence", ["insufficient-evidence"] = "insufficient evidence",
    concern_noted = "concern noted", ["concern-noted"] = "concern noted",
    reprimanded = "reprimand",
    commend = "commendation", commended = "commendation",
    doctrine_review = "doctrine review", ["doctrine-review"] = "doctrine review",
    relief_recommended = "relief recommended", ["relief-recommended"] = "relief recommended", relieve = "relief recommended",
}
local function cleanField(v, maxLen)
    local s = tostring(v or "")
    if s == "" then return "" end
    if A.CleanSayLine then return A.CleanSayLine(s, maxLen) end
    return s:gsub("\\n", " "):gsub('\\"', '"'):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, maxLen)
end

-- pure: read a statement {statement, responsibility}; nil = no usable statement (the hearing is held, never invented)
function A.BoardStatement(raw, h)
    if h and h.clearance then return A.ClearanceReviewStatement and A.ClearanceReviewStatement(raw) end -- CODEX CL3
    local obj = A.DecodeJsonLoose and A.DecodeJsonLoose(raw) or nil
    local rawS, rawR
    if type(obj) == "table" then
        rawS = type(obj.statement) == "string" and obj.statement or nil
        rawR = obj.responsibility
    else
        local t = tostring(raw or "")
        rawS = t:match('"statement"%s*:%s*"([^"]*)"')
        rawR = t:match('"responsibility"%s*:%s*"([^"]*)"')
    end
    local s = rawS and cleanField(rawS, 400) or ""
    if #s < 12 then return nil end
    local r = A.NormalizeChoice and A.NormalizeChoice(rawR, BOARD_RESP_CHOICES, BOARD_RESP_SYNONYMS)
        or tostring(rawR or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if not BOARD_RESP_CHOICES[r] then r = "share" end
    return { statement = s:sub(1, 400), resp = r }
end
-- pure: read a finding; only the fixed list counts, and it needs a reason
function A.BoardFinding(raw, h)
    if h and h.clearance then return A.ClearanceReviewFinding and A.ClearanceReviewFinding(raw) end -- CODEX CL3
    local obj = A.DecodeJsonLoose and A.DecodeJsonLoose(raw) or nil
    local rawF, rawReason
    if type(obj) == "table" then
        rawF = obj.finding
        rawReason = type(obj.reason) == "string" and obj.reason or ""
    else
        local t = tostring(raw or "")
        rawF = t:match('"finding"%s*:%s*"([^"]*)"')
        rawReason = t:match('"reason"%s*:%s*"([^"]*)"') or ""
    end
    local f = A.NormalizeChoice and A.NormalizeChoice(rawF, BOARD_FINDING_CHOICES, BOARD_FINDING_SYNONYMS)
        or tostring(rawF or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if not BOARD_FINDING_CHOICES[f] then return nil end
    local reason = cleanField(rawReason, 300)
    if #reason < 12 then return nil end
    return { finding = f, reason = reason:sub(1, 300) }
end

local function evidenceText(h)
    return "THE EVIDENCE (" .. tostring(h.kind) .. ", from the fleet's own records - fact, not opinion): " .. tostring(h.evidence) .. "."
        .. ((h.report and h.report ~= "") and (" Their own after-action report: \"" .. h.report .. "\".") or "")
end
function A.BoardStatementPrompt(h, card)
    if h.clearance and A.ClearanceReviewStatementPrompt then return A.ClearanceReviewStatementPrompt(h, card) end -- CODEX CL3
    local s = "You are " .. tostring(h.who) .. ", an officer in the player's fleet" .. (h.ship ~= "" and (", commanding the " .. h.ship) or "")
        .. ". A BOARD OF INQUIRY under " .. tostring(h.boardName or "a senior officer") .. " has asked for your statement. " .. evidenceText(h)
    if A.CommandTemperament and card then s = s .. " " .. A.CommandTemperament(card) end
    if card and type(card.persona) == "string" and card.persona ~= "" then s = s .. " Your manner: " .. card.persona .. "." end
    return s .. " Speak for yourself, in your own voice: explain, admit, argue the circumstances - but the evidence above happened,"
        .. " and you may name another officer only if the evidence names them. Invent no orders, witnesses or losses."
        .. '\nAnswer ONLY with JSON: {"statement":"<2-3 sentences, in your own voice>","responsibility":"accept|share|dispute"}'
end
function A.BoardFindingPrompt(h, st, card)
    if h.clearance and A.ClearanceReviewFindingPrompt then return A.ClearanceReviewFindingPrompt(h, st, card) end -- CODEX CL3
    local s = "You are " .. tostring(h.boardName or "a senior officer") .. ", sitting as the BOARD OF INQUIRY on " .. tostring(h.who)
        .. (h.ship ~= "" and (" of the " .. h.ship) or "") .. ". " .. evidenceText(h)
        .. " THEIR STATEMENT (" .. tostring(st.resp) .. "s responsibility): \"" .. tostring(st.statement) .. "\"."
    if A.CommandTemperament and card then s = s .. " " .. A.CommandTemperament(card) end
    return s .. " Judge from the evidence; their statement is their account, not proof. Nothing on record says anything was deliberate unless"
        .. " the evidence says so. Your finding is a record - you demote and relieve no one; relief is the commander's decision."
        .. '\nAnswer ONLY with JSON: {"finding":"' .. table.concat(A.BOARD_FINDINGS, "|") .. '","reason":"<1-2 sentences, citing the evidence>"}'
end

-- pure: the comm and the facts a finished hearing leaves
function A.BoardRecord(h, st, f, date)
    local head = (date ~= "" and (date .. ": ") or "") .. "a board under " .. tostring(h.boardName or "a senior officer") .. " heard "
        .. tostring(h.kind) .. " - " .. tostring(h.evidence)
    local subj = "[inquiry] " .. head .. ". Your statement: \"" .. st.statement .. "\". Finding: " .. f.finding .. " - " .. f.reason
    local sat = "[inquiry sat] You sat the board on " .. tostring(h.who) .. " (" .. tostring(h.kind) .. "). Finding: " .. f.finding .. " - " .. f.reason
    local body = "The evidence: " .. tostring(h.evidence) .. ".\n" .. tostring(h.who) .. ": \"" .. st.statement .. "\"\nFinding ("
        .. tostring(h.boardName or "the board") .. "): " .. f.finding:upper() .. " - " .. f.reason
        .. ((f.finding == "relief recommended") and ("\nThe board recommends relieving " .. tostring(h.who) .. ". That decision is yours.") or "")
        .. ((st.resp == "dispute" and (f.finding == "reprimand" or f.finding == "concern noted" or f.finding == "relief recommended"))
            and ("\n" .. tostring(h.who) .. " disputes it.") or "")
    return subj, sat, body
end

-- CODEX CL3: a hearing result stays in the existing ledger until its case owner confirms consumption.
local function protected(row)
    return type(row) == "table" and row.clearance ~= nil
        and (type(row.clearance) ~= "table" or row.clearance.v ~= 1 or row.clearance.applied ~= true)
end
local function trim(rows)
    while #rows > A.BOARD.KEEP do
        local remove
        for i = #rows, 1, -1 do if not protected(rows[i]) then remove = i; break end end
        if not remove then break end
        table.remove(rows, remove)
    end
end
local function securityCount()
    local n = 0
    for _, h in pairs(A._boards.pending) do if h.clearance then n = n + 1 end end
    for _, rows in ipairs({ A._boards.list, A._boards.closed }) do
        for _, row in ipairs(rows) do if protected(row) then n = n + 1 end end
    end
    return n
end

local function save()
    if unavailable or not A._boardsHydrated or not (A.StoreCard and A.NewCard) then dirty = true; return false end
    local c = A.NewCard()
    local ids, pending, order = {}, {}, {}
    for id in pairs(A._boards.done) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(A._boards.order) do
        local h = A._boards.pending[id]
        if h then pending[#pending + 1], order[#order + 1] = packet(h), id end
    end
    A._boards.order = order
    -- EncodeCard owns the outer card.v and normalizes it to the shared schema.
    -- bv is this ledger's independent format; historical cards have no bv.
    c.bv, c.list, c.done, c.pending, c.closed = 2, A._boards.list, ids, pending, A._boards.closed
    -- A nil return from the established store guard means its post-read flush owns the write.
    local ok, result = pcall(A.StoreCard, TOKEN, c)
    dirty = not ok or result == false
    if not ok then log("inquiry ledger store failed: " .. tostring(result)) end
    return not dirty
end
function A.BoardHydrate(after)
    if A._boardsHydrated then if after then after(not unavailable) end return end
    if after then waiting[#waiting + 1] = after end
    if loading or not A.LoadCard then return end
    loading = true
    local settled = false
    A.LoadCard(TOKEN, function(card, why)
        if settled or AI_Influence ~= A or A._boardEpoch ~= epoch then return end
        settled = true
        local bad = (card == nil and why and why ~= "empty") or (A.CardRoute and A.CardRoute(TOKEN) ~= TOKEN)
        if card ~= nil then
            bad = bad or type(card) ~= "table" or (card.bv ~= nil and card.bv ~= 2)
            if not bad then
                bad = (card.list ~= nil and not array(card.list)) or (card.done ~= nil and not array(card.done))
                    or (card.closed ~= nil and not array(card.closed)) or (card.pending ~= nil and not array(card.pending))
                    or (card.bv == 2 and card.pending == nil)
            end
            if not bad then
                for _, id in ipairs(card.done or {}) do if type(id) ~= "string" or id == "" then bad = true; break end end
                local seen, done = {}, {}
                for _, id in ipairs(card.done or {}) do done[id] = true end
                for _, h in ipairs(card.pending or {}) do
                    if not packet(h) or seen[h.id] or done[h.id] then bad = true; break end
                    seen[h.id] = true
                end
            end
            if not bad then
                for _, id in ipairs(card.done or {}) do A._boards.done[id] = true end
                A._boards.list, A._boards.closed = card.list or {}, card.closed or {}
                for _, h in ipairs(card.pending or {}) do
                    if not A._boards.done[h.id] then
                        local p = packet(h)
                        A._boards.pending[p.id] = p
                        A._boards.order[#A._boards.order + 1] = p.id
                        A._boardQueue[#A._boardQueue + 1] = p
                        log("AIC BOARD recovered " .. p.id .. " with its original evidence; retries spent=" .. tostring(p.tries or 0))
                    end
                end
            end
        end
        if bad then
            unavailable = "the stored inquiry ledger is unavailable or unsupported"
            log(unavailable .. " - no hearing or overwrite")
        end
        A._boardsHydrated, loading = true, false
        local callbacks = waiting; waiting = {}
        for _, cb in ipairs(callbacks) do
            local ok, err = pcall(cb, not unavailable)
            if not ok then log("hydration continuation failed: " .. tostring(err)) end
        end
    end)
end

-- live: a real record asks for a board (h = { id, kind, seed, who, ship, cmdr, evidence, hour })
function A.BoardConvene(h, after)
    h = packet(h)
    if not h then if after then after(false, "The hearing reference is invalid.") end; return false end
    if not h.clearance and A.CorpsOutsideNavy and A.CorpsOutsideNavy(tok(h.seed)) then
        if after then after(false, "Civilian crew are outside naval boards of inquiry.") end
        return false
    end
    A.BoardHydrate(function(ready)
        if not ready then if after then after(false, "The inquiry ledger is unavailable.") end; return end
        if A._boards.done[h.id] or A._boards.pending[h.id] then if after then after(true) end; return end
        if h.clearance and securityCount() >= A.BOARD.KEEP then -- CODEX CL3: bound retained work before asking the model.
            if after then after(false, "The review docket is full; try the held case again after a decision is delivered.") end
            return
        end
        A._boards.pending[h.id] = h
        A._boards.order[#A._boards.order + 1] = h.id
        A._boardQueue[#A._boardQueue + 1] = h
        save()
        if after then after(true) end -- queued, not proof of durable storage or a finding.
        log("AIC BOARD convened on " .. tostring(h.who) .. " (" .. tostring(h.kind) .. "): " .. tostring(h.evidence):sub(1, 160))
    end)
    return true
end
-- Internal cleanup only: an exact case/revision may release its own historical result, never access or another case.
function A.BoardClearanceConsumed(id, tk, caseID, revision)
    if type(id) ~= "string" or type(tk) ~= "string" or type(caseID) ~= "string" or type(revision) ~= "number"
        or revision < 1 or revision ~= math.floor(revision) or revision == math.huge
        or id ~= "clearance:" .. caseID .. ":" .. revision then return false end
    A.BoardHydrate(function(ready)
        if not ready then return end
        local h = A._boards.pending[id]
        local p = h and h.clearance
        if type(p) == "table" and p.v == 1 and p.tk == tk and p.id == caseID and p.rev == revision then
            active[id], A._boards.pending[id], A._boards.done[id] = nil, nil, true
            for i = #A._boardQueue, 1, -1 do if A._boardQueue[i].id == id then table.remove(A._boardQueue, i) end end
            local closed = packet(h)
            closed.clearance.applied, closed.why = true, "the access case was settled before this hearing completed"
            table.insert(A._boards.closed, 1, closed); trim(A._boards.closed); save()
            return -- old callbacks fail the original pending/epoch guard; no finding or refund is invented.
        end
        for _, rows in ipairs({ A._boards.list, A._boards.closed }) do
            for _, row in ipairs(rows) do
                local p = type(row) == "table" and row.clearance
                if type(row) == "table" and row.id == id and type(p) == "table" and p.v == 1 and p.tk == tk and p.id == caseID and p.rev == revision then
                    if p.applied ~= true then p.applied = true; save() end
                    return
                end
            end
        end
        if not h and not A._boards.done[id] then A._boards.done[id] = true; save() end -- no finding; this settled case must not be convened later.
    end)
    return true
end

local function hold(h, why, retry)
    if not live(h) then return end
    active[h.id] = nil
    -- a model that gave no usable answer gets ONE more sitting; a missing board never does (fail closed)
    if retry and (h.tries or 0) < 1 then
        h.tries = 1; A._boardQueue[#A._boardQueue + 1] = h; why = why .. " (one more sitting queued)"
    else
        -- Terminal without a finding is distinct from a completed judgement. Retain the cause/evidence.
        local closed = packet(h); closed.why = why
        table.insert(A._boards.closed, 1, closed)
        trim(A._boards.closed)
        A._boards.pending[h.id], A._boards.done[h.id] = nil, true
    end
    save()
    log("AIC BOARD on " .. tostring(h.who) .. " held - " .. why)
end
-- #906 S1 the call was refused (nobody sat): the hearing goes back to the head of the queue, its one retry NOT spent
local function deferHearing(h, err)
    if not live(h) then return end
    active[h.id] = nil
    table.insert(A._boardQueue, 1, h)
    save()
    -- #906 S1 fix (review L10): nobody sat, so the galaxy's council gap the release spent comes back as a short retry stamp (60 s)
    local st, now = A._stratSt, (GetCurTime and GetCurTime()) or 0
    if st and (tonumber(st.nextAt) or 0) > now + 60 then st.nextAt = now + 60 end
    log("AIC BOARD on " .. tostring(h.who) .. " deferred (" .. tostring(err) .. ") - nobody sat; it sits at a later gap")
end
local function sit(h)
    if not live(h) then return end
    if not (A.LoadCard and A.SendDirect) then deferHearing(h, "the hearing service is unavailable"); return end
    local run = { h = h, phase = "corps" }
    active[h.id] = run
    local ticket=A.LlmAllow and A.LlmAllow("careers",{what=tostring(h.seed),max_tokens=260}) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("military","board","budget held") end
        deferHearing(h,ticket.held);return
    end
    local subjTok = tok(h.seed)
    if not h.clearance and A.CorpsOutsideNavy and A.CorpsOutsideNavy(subjTok) then
        if A.LlmRelease then A.LlmRelease(ticket) end
        hold(h, "civilian crew are outside naval boards of inquiry")
        return
    end
    local function proceed(stCorps)
        if not current(run, "corps") then return end
        run.phase = "subject"
        local auth = A.BoardAuthority(stCorps, subjTok, h.cmdr)
        if not auth then if A.LlmRelease then A.LlmRelease(ticket) end;hold(h, "no officer senior to him to sit the board") return end
        A.LoadCard(subjTok, function(scard)
            if not current(run, "subject") then return end
            run.phase = "authority"
            scard = type(scard) == "table" and scard or nil
            -- reports he already made (his own after-action report on the fight)
            for i = #((scard and scard.facts) or {}), 1, -1 do
                local t = tostring(scard.facts[i].t or "")
                if h.kind == "losses in action" and t:find("^After the fight") then h.report = t:gsub("^After the fight %b():%s*", ""):sub(1, 220); break end
            end
            A.LoadCard(auth.token, function(bcard)
                if not current(run, "authority") then return end
                run.phase = "statement"
                bcard = type(bcard) == "table" and bcard or nil
                h.boardName = auth.name or (bcard and bcard.name) or "the officer's commander"
                if h.clearance and (not A.ClearanceReviewBoardCheck or not A.ClearanceReviewBoardCheck(h, auth, scard, bcard)) then
                    if A.LlmRelease then A.LlmRelease(ticket) end
                    if A.ClearanceReviewBoardOn and not A.ClearanceReviewBoardOn() then deferHearing(h, "clearance reviews paused")
                    else hold(h, "the clearance case or reviewing authority changed") end
                    return
                end
                A.SendDirect({ { role = "system", content = A.BoardStatementPrompt(h, scard) } }, { bg = true, max_tokens = 260, response_format = { type = "json_object" }, cat = "careers",ticket=ticket }, function(ok, raw, _, err)
                    if not current(run, "statement") then return end
                    run.phase = "finding"
                    if h.clearance and (not A.ClearanceReviewBoardOn or not A.ClearanceReviewBoardOn()) then deferHearing(h, "clearance reviews paused"); return end
                    if A.LlmHeld and A.LlmHeld(err) then return deferHearing(h, err) end   -- #906 S1 nobody sat: the hearing waits
                    local st = A.BoardStatement(ok and raw or nil, h)
                    if not st then hold(h, "no usable statement: " .. tostring(raw):gsub("%s+", " "):sub(1, 160), true) return end
                    local function askFinding(reviewCard)
                    if not current(run, "finding") then return end
                    A.SendDirect({ { role = "system", content = A.BoardFindingPrompt(h, st, reviewCard) } }, { bg = true, max_tokens = 220, response_format = { type = "json_object" }, cat = "careers",ticket=ticket }, function(ok2, raw2, _, err2)
                        if not current(run, "finding") then return end
                        run.phase = "settling"
                        if h.clearance and (not A.ClearanceReviewBoardOn or not A.ClearanceReviewBoardOn()) then deferHearing(h, "clearance reviews paused"); return end
                        if A.LlmHeld and A.LlmHeld(err2) then return deferHearing(h, err2) end
                        local f = A.BoardFinding(ok2 and raw2 or nil, h)
                        if not f then hold(h, "no usable finding: " .. tostring(raw2):gsub("%s+", " "):sub(1, 160), true) return end
                        local date = (A.HonoursDate and A.HonoursDate(h.hour or ((A.GameDay and A.GameDay()) or 0))) or ""
                        local subj, sat, body = A.BoardRecord(h, st, f, date)
                        active[h.id], A._boards.pending[h.id], A._boards.done[h.id] = nil, nil, true
                        table.insert(A._boards.list, 1, { id = h.id, d = date, who = h.who, tok = subjTok, ship = h.ship, board = h.boardName, kind = h.kind,   -- tok: #886/#887 S1 review (law-ui 11) - names collide
                            evidence = h.evidence, statement = st.statement, resp = st.resp, finding = f.finding, reason = f.reason,
                            clearance = h.clearance and packet(h).clearance or nil }) -- CODEX CL3
                        trim(A._boards.list)
                        publications[#publications + 1] = function()
                            if h.clearance then -- CODEX CL3: access owner verifies the actual saved result before any effect/notice.
                                if A.ClearanceReviewOnBoardResult then A.ClearanceReviewOnBoardResult(h) end
                                return
                            end
                            local _ck = ({ ["exonerated"] = "exonerated", ["concern noted"] = "concern", ["reprimand"] = "reprimand",
                                ["commendation"] = "commended", ["relief recommended"] = "relief" })[f.finding]
                            if _ck and A.ConfEvent then pcall(A.ConfEvent, subjTok, _ck, "board:" .. tostring(h.id)) end   -- #745
                            if A.WithCard and A.AddCardFact then
                                A.WithCard(subjTok, function(c) A.AddCardFact(c, subj, "game_observed", 13, "report") end)
                                A.WithCard(auth.token, function(c) A.AddCardFact(c, sat, "game_observed", 8, "report") end)
                            end
                            local bt = "BOARD OF INQUIRY - " .. tostring(h.who)
                            -- CLAUDE VOICE-ALL V7 (AGENT-WAYS): the board's president gives its finding in their own words
                            local pres = { token = auth and auth.token, name = tostring(h.boardName or (auth and auth.name) or ""), role = "president of the board of inquiry on " .. tostring(h.who), officer = true }
                            if not (A.VoiceFrom and A.VoiceFrom(pres, bt, body, "normal", "", nil, "Fleet Board", "personnel")) then
                                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = bt, sender = "Fleet Board", priority = "normal", cmdid = "", body = body }) end)
                            end
                            log("AIC BOARD finding on " .. tostring(h.who) .. " by " .. tostring(h.boardName) .. ": " .. f.finding .. " (" .. st.resp .. ") - " .. f.reason:sub(1, 160))
                            -- CLAUDE (Codex paused) 572 LOSS-ARC-1 beat 2: an order that lost a ship - the officers under him are told (aic_lossarc.lua)
                            if A.LossBoardFinding then pcall(A.LossBoardFinding, h, st, f) end
                        end
                        save()
                        publishSaved()
                    end)
                    end
                    if h.clearance then
                        if not A.ClearanceReviewBoardRead then hold(h, "the clearance review reader is unavailable"); return end
                        A.ClearanceReviewBoardRead(h, function(valid, freshCard)
                            if not current(run, "finding") then return end
                            if not valid then
                                if A.ClearanceReviewBoardOn and not A.ClearanceReviewBoardOn() then deferHearing(h, "clearance reviews paused")
                                else hold(h, "the clearance case or reviewer changed before the finding") end
                                return
                            end
                            askFinding(freshCard)
                        end)
                    else askFinding(bcard) end
                end)
            end)
        end)
    end
    if A.CorpsEnsure then A.CorpsEnsure(proceed) else proceed(nil) end
end

-- the poll tick: ONE hearing per galaxy-wide gap (shared with the Councils and the after-action reviews)
function A.BoardTick()
    if not A._boardsHydrated then A.BoardHydrate(); return end
    if unavailable or (dirty and not save()) then return end
    publishSaved()
    if #A._boardQueue == 0 then return end
    local now = (GetCurTime and GetCurTime()) or 0
    local st = A._stratSt
    if st and now < (st.nextAt or 0) then return end
    -- #906 S1 fix (review L10/E13): while the service cannot take the call (out of credit, no probe due; or a 429 pause) nothing is
    -- released - the hearing keeps its place and the gap is not spent
    if A.LlmServiceWait and (tonumber(A.LlmServiceWait()) or 0) > 0 then return end
    local index -- CODEX CL3: paused security work cannot block an ordinary inquiry.
    for i, pending in ipairs(A._boardQueue) do
        if not pending.clearance or (A.ClearanceReviewBoardOn and A.ClearanceReviewBoardOn()) then index = i; break end
    end
    if not index then return end
    local h = table.remove(A._boardQueue, index)
    if st and A.StratNextGap then st.nextAt = now + A.StratNextGap(A.STRAT_CFG or {}, math.random()) end
    log("AIC BOARD sits on " .. tostring(h.who))
    sit(h)
end

-- CLAUDE (Codex paused) 572 DEBUG RUN NOW (behind Test commands): the next hearing waiting sits now - the real hearing with its
-- real evidence, only the wait for the shared gap skipped
function A.BoardSitNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if not A._boardsHydrated then A.BoardHydrate(); return false, "the inquiry ledger is still loading - press again" end
    if unavailable then return false, "the inquiry ledger is unavailable" end
    local index
    for i, pending in ipairs(A._boardQueue) do
        if not pending.clearance or (A.ClearanceReviewBoardOn and A.ClearanceReviewBoardOn()) then index = i; break end
    end
    if not index then return false, "no hearing is waiting" end
    local h = table.remove(A._boardQueue, index)
    log("AIC BOARD sits on " .. tostring(h.who) .. " (run now)")
    sit(h)
    return true, "the board sits on " .. tostring(h.who) .. " now"
end

-- the officer's prompt: the newest hearing on his record (or the one he sat), evidence and finding kept apart
function A.BoardPromptBlock(card)
    if type(card) ~= "table" then return "" end
    local best, bd, sat
    for _, f in ipairs(card.facts or {}) do
        local t = tostring(f.t or "")
        if (t:find("^%[inquiry%] ") or t:find("^%[inquiry sat%] ")) and (not bd or (tonumber(f.d) or 0) >= bd) then
            best, bd, sat = t, tonumber(f.d) or 0, t:find("^%[inquiry sat%]") ~= nil
        end
    end
    if not best then return "" end
    if sat then return " A BOARD YOU SAT - " .. best:gsub("^%[inquiry sat%]%s*", "") end
    return " A BOARD OF INQUIRY SAT ON YOU - " .. best:gsub("^%[inquiry%]%s*", "")
        .. " The evidence is fact; the finding is the board's judgement, and you may still disagree with it."
end

log("aic_board.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(TOKEN, save, A.BoardHydrate) end   -- #781 never write before the read
