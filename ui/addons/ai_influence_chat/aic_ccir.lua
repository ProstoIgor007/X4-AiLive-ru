-- aic_ccir.lua - COMMANDER'S CRITICAL INFORMATION REQUIREMENTS (#540, GH #19, minimum slice).
--
-- commander need -> typed requirement -> real X4 evidence -> exactly-once resolution -> his next decision.
-- An officer's plan review may ask for ONE thing it lacks: the hostile strength in a named sector. MD keeps the
-- requirement (Cards.$ccir, one open per officer) and closes it only when one of the player's ships is actually in
-- that sector and the engine counts what is hostile there (Ccir_watch); 30 min without evidence = expired, visibly.
-- The model may ask; it never answers its own question and never marks it complete.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][CCIR] " .. tostring(msg)) end
end

-- #735 (GH #36, slice 1: sector reconnaissance) pure: MD's recon report -> the player's intel ledger entry, the comm, and the
-- honours line. Wire: ok=1|sector=|owner=|ship=|id=|seed=|officer=|ev=|sta=  (ok=0|why= on a failed or expired task).
-- What he saw is an OBSERVATION (credibility 100), signed by the officer and ship that went - not a rumour, not a guess.
function AI_Influence.ReconReport(param, day)
    local q = {}
    for k, v in tostring(param or ""):gmatch("([^=|]+)=([^|]*)") do q[k] = v end
    if q.ok ~= "1" then
        return { ok = false, title = "RECON FAILED - " .. tostring(q.sector or "?"),
                 body = tostring(q.officer or "Your officer") .. " could not complete the reconnaissance of " .. tostring(q.sector or "the sector") .. ": " .. tostring(q.why or "no report") .. "." }
    end
    local sec = tostring(q.sector or "?")
    local seen = tostring(q.ev or "") .. ((tostring(q.sta or "") ~= "") and ("; stations: " .. q.sta) or "")
    if tostring(q.scanned or "") ~= "" then seen = seen .. "; telemetry scanned: " .. tostring(q.scanned) end
    if tostring(q.anom or "") ~= "" then seen = seen .. "; anomalies: " .. tostring(q.anom) end
    if tostring(q.shady or "") ~= "" then seen = seen .. "; black-market contacts: " .. tostring(q.shady) end
    local how = "reconnoitred by " .. tostring(q.officer or "an officer") .. " aboard the " .. tostring(q.ship or "?")
    local cell = tostring(q.cell or ""):match("^(%-?%d+,%-?%d+)$")
    local skey = cell and ("recon:" .. sec .. ":" .. cell) or ("recon:" .. sec)
    return { ok = true, sector = sec, id = q.id, seed = q.seed,
             scanned = (tostring(q.scanned or "") ~= "") and q.scanned or nil,
             scids = (tostring(q.scids or "") ~= "") and q.scids or nil,
             anom = (tostring(q.anom or "") ~= "") and q.anom or nil,
             shady = (tostring(q.shady or "") ~= "") and q.shady or nil,
             shadyst = (tostring(q.shadyst or "") ~= "") and q.shadyst or nil,
             entry = { sid = skey .. ":" .. tostring(day or 0), skey = skey, tt = sec .. ": " .. seen, d = day,
                       src = tostring(q.owner or ""), srcNpc = (tostring(q.seed or "") ~= "") and ("npc" .. tostring(q.seed):gsub("%-", "m")) or nil,
                       cred = 100, org = "player", tier = "high", how = how, dom = "military" },
             title = "RECON REPORT - " .. sec,
             body = tostring(q.officer or "Your officer") .. " (" .. tostring(q.ship or "?") .. ") reports from " .. sec .. ": " .. seen .. "." }
end
if RegisterEvent then
    RegisterEvent("AIChat.recon_report", function(_, param)
        local r = AI_Influence.ReconReport(param, (AI_Influence.GameDay and AI_Influence.GameDay()) or 0)
        if AI_Influence.ReconPayoffIngestReport then pcall(AI_Influence.ReconPayoffIngestReport, param, r) end
        if r.ok and AI_Influence.RecordIntel then pcall(AI_Influence.RecordIntel, r.entry, "player") end
        if AddUITriggeredEvent then
            local rp = r.ok and "normal" or "high"
            -- CLAUDE VOICE-ALL V7 (AGENT-WAYS)
            if not (AI_Influence.VoicePersonnel and AI_Influence.VoicePersonnel(r.title, r.body, rp, tostring(r.id or ""),
                    "A recon you ordered has reported, and you are telling the commander what it found.", nil, "Fleet Intelligence")) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = r.title, body = r.body,
                    sender = "Fleet Intelligence", priority = rp, cmdid = tostring(r.id or "") }) end)
            end
        end
        -- the Deep Recon badge counts it (#732's tally, same receipt shape)
        if r.ok and r.id and AI_Influence.HonoursOnOrderEnd then
            pcall(AI_Influence.HonoursOnOrderEnd, { line = "step 1 recon to " .. tostring(r.id) .. ": COMPLETED - reconnaissance reported" })
        end
        log("RECON " .. (r.ok and "REPORT " or "FAILED ") .. tostring(r.title) .. " :: " .. tostring(r.body):sub(1, 200))
    end)
end

-- the model's request, validated: { sector, why } or nil. A placeholder or an empty name asks for nothing.
function AI_Influence.CcirRequest(c)
    if type(c) ~= "table" then return nil end
    local s = tostring(c.sector or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local low = s:lower()
    if s == "" or #s > 60 or low:find("<", 1, true) or low == "sector" or low == "none" or low == "n/a" then return nil end
    return { sector = s:gsub("|", "/"), why = tostring(c.why or ""):gsub("|", "/"):sub(1, 160) }
end

-- MD's status line -> the officer's prompt block.  "state :: sector :: why :: evidence :: minutes"
function AI_Influence.CcirBlock(status)
    local t = tostring(status or "")
    if t == "" then
        return "\n\nINTELLIGENCE: if you need something you do not know before acting - the hostile strength in a sector"
            .. " none of your ships is in - ask for it with \"ccir\". It is answered only when one of the player's ships"
            .. " actually observes that sector; never assume the answer."
    end
    local f = {}
    for part in (t .. " :: "):gmatch("(.-) :: ") do f[#f + 1] = part end
    local state, sector, why, ev, age = f[1] or "", f[2] or "?", f[3] or "", f[4] or "", f[5] or ""
    if state == "open" then
        return "\n\nYOUR INTELLIGENCE REQUEST (" .. sector .. (why ~= "" and (": " .. why) or "") .. ") is STILL OPEN - no ship"
            .. " of ours has observed it yet. You do NOT know what is there; do not act as if you did."
    elseif state == "answered" then
        return "\n\nYOUR INTELLIGENCE REQUEST WAS ANSWERED (engine observation, not a report): " .. sector .. " - " .. ev
            .. (age ~= "" and (", " .. age .. " min ago") or "") .. ". Use it; it ages."
    elseif state == "expired" then
        return "\n\nYOUR INTELLIGENCE REQUEST on " .. sector .. " EXPIRED unanswered - no ship of ours went there. You still"
            .. " do not know; ask again or act without it."
    end
    return ""
end

function AI_Influence.CcirOpen(cmdid, raw)
    local r = AI_Influence.CcirRequest(raw)
    if not r or not cmdid or cmdid == "" then return end
    pcall(function() AddUITriggeredEvent("ai_influence", "ccir_open", { by = tostring(cmdid), sector = r.sector, why = r.why }) end)
    local rationale = r.why ~= "" and (" - " .. r.why) or ""
    log("CCIR requested by " .. tostring(cmdid) .. ": " .. r.sector .. rationale)
end

log("aic_ccir.lua loaded")
