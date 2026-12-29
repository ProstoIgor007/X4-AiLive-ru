-- aic_whereabouts.lua - WHERE IS A POSTED OFFICER? (#825, GH #41 / SPEC-824 piece 1)
--
-- Ken, live 2026-10-25: "my fleet tracker has lost my commodore, but she is still considered posted to the position, I can't
-- determine if she is alive or not but the position is filled". Commodore Xiaowen Jackson left the Aegis's helm (her entity
-- was gone at 153610; the Aegis now has nobody in its posts) and the corps kept her billet FILLED with no word of her.
--
-- After every corps census, an officer who holds a billet but commands no ship is looked for, by his persistent seed, in the
-- crew of every ship and station of the commander's (MD Corps_whereabouts: people.list, the engine's own templates; plus the
-- control posts). What the engine finds is what the commander is told: OFF POST aboard X (in his crew, or in transit there), AT A
-- POST elsewhere, or MISSING - not found aboard anything of his. The billet is not taken from him on a guess: it stays his, and
-- says the truth.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][WHERE] " .. tostring(m)) end end

A.WHERE = { MAX = 10 }
-- #133 a missing officer's post is held this many game days, then vacated (relieved, announced) so it can be filled; 0 = until
-- there is word (the old rule). SETTING MILITARY > OFFICERS "A missing officer's post is held for".
A.CORPS_MISSING_HOLD = A.CORPS_MISSING_HOLD or 3

-- pure: a card token (npc<seed with - as m>) -> the engine seed string
function A.WhereSeed(token)
    local s = tostring(token or ""):match("^npc(.+)$")
    return s and (s:gsub("^m", "-")) or nil
end

-- pure: seated officers the census did not see -> { {id, occ, seed}, ... } (at most MAX); the seen ones lose any old finding
function A.WhereUnseen(st, officers)
    local seen, out = {}, {}
    for _, o in ipairs(officers or {}) do seen[tostring(o.token)] = true end
    for id, occ in pairs(type(st) == "table" and st.seat or {}) do
        if type(occ) == "table" and occ.t then
            if seen[occ.t] then
                occ.wb = nil
            elseif #out < A.WHERE.MAX then
                local sd = A.WhereSeed(occ.t)
                if sd then out[#out + 1] = { id = id, occ = occ, seed = sd } end
            end
        end
    end
    table.sort(out, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return out
end

-- pure: MD's answer "seed~state~where~idcode~role~transit~sector^..." -> { [seed] = {st, where, id, role, transit, sec} }
function A.WhereParse(param)
    local rows = tostring(param or ""):match("rows=(.*)$") or ""
    local out = {}
    for rec in rows:gmatch("([^%^]+)") do
        local sd, st, wh, id, role, tr, sec = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)~(.*)$")
        if sd and sd ~= "" then
            out[sd] = { st = st, where = wh, id = id, role = (role or ""):gsub("^entityrole%.", ""), transit = tr == "1", sec = sec }
        end
    end
    return out
end

-- pure: what the commander reads (corps details, the report)
function A.WhereText(wb)
    if type(wb) ~= "table" then return nil end
    if wb.st == "missing" then
        return "MISSING - not at a post, and not aboard any ship or station of yours" .. (wb.since and (" (since day " .. wb.since .. ")") or "")
    elseif wb.st == "crew" then
        return (wb.transit and "IN TRANSIT to " or "OFF POST - aboard ") .. tostring(wb.where) .. (wb.id ~= "" and (" " .. wb.id) or "")
            .. ((wb.role ~= "" and wb.role ~= "nil") and (", as " .. wb.role:gsub("_", " ")) or "") .. ((wb.sec or "") ~= "" and (" (" .. wb.sec .. ")") or "")
    elseif wb.st == "suit" then   -- #831 adrift in a space suit (vanilla ejects the pilot last)
        return "ADRIFT in a space suit" .. (wb.id ~= "" and (" " .. wb.id) or "") .. ((wb.sec or "") ~= "" and (" in " .. wb.sec) or "")
    elseif wb.st == "post" then
        return "AT A POST - " .. tostring(wb.where) .. (wb.id ~= "" and (" " .. wb.id) or "") .. ((wb.sec or "") ~= "" and (" (" .. wb.sec .. ")") or "")
    end
    return nil
end

local function day() return (A.GameDay and A.GameDay()) or 0 end

-- pure: "whereis <name>" -> the census officer(s) whose name holds it -> o | nil, why
function A.WhereFind(officers, name)
    local q = tostring(name or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if q == "" then return nil, "whereis <name>" end
    local hit
    for _, o in ipairs(officers or {}) do
        if tostring(o.name or ""):lower():find(q, 1, true) then
            if hit and hit.seed ~= o.seed then return nil, "more than one officer is named like that - give more of the name" end
            hit = o
        end
    end
    if not hit then return nil, "no officer of yours is named like that" end
    return hit
end
-- ask the engine; the answer comes back on corps_whereabouts as a comm
function A.WhereIs(name)
    local o, why = A.WhereFind(A._corpsOfficersAll or A._corpsOfficers, name)
    if not o then
        -- a billet holder the census no longer sees (the missing ones) can be asked for by name too
        local st = A._corps
        for _, occ in pairs(type(st) == "table" and st.seat or {}) do
            if type(occ) == "table" and tostring(occ.n or ""):lower():find(tostring(name or ""):lower(), 1, true) and A.WhereSeed(occ.t) then
                o = { seed = A.WhereSeed(occ.t), name = occ.n }
            end
        end
        if not o then return false, why end
    end
    A._whereProbe = { seed = tostring(o.seed), name = o.name }
    pcall(function() AddUITriggeredEvent("ai_influence", "corps_whereabouts", { n = 1, s1 = tostring(o.seed) }) end)
    log("WHEREIS " .. tostring(o.name) .. " (" .. tostring(o.seed) .. ") - asking the engine")
    return true, "Asking every ship and station of yours where " .. tostring(o.name) .. " is."
end

if RegisterEvent then
    -- after every census: ask MD where the unseen ones are
    RegisterEvent("AIChat.corps_officers", function(_, p)
        local st = A._corps
        if type(st) ~= "table" or not A.CorpsOfficersParse then return end
        local un = A.WhereUnseen(st, A.CorpsOfficersParse(p))
        if #un == 0 then return end
        local q = { n = #un }
        for i, u in ipairs(un) do q["s" .. i] = u.seed end
        pcall(function() AddUITriggeredEvent("ai_influence", "corps_whereabouts", q) end)
        local nm = {}
        for _, u in ipairs(un) do nm[#nm + 1] = tostring(u.occ.n) end
        log("posted but at no post: " .. table.concat(nm, ", ") .. " - asking where they are")
    end)
    RegisterEvent("AIChat.corps_whereabouts", function(_, p)
        local st = A._corps
        if type(st) ~= "table" then return end
        local found, changed = A.WhereParse(p), false
        local pr = A._whereProbe
        -- #886/#887 S1: an answer to the personnel roster's own question (tag=pers) is not the WHEREIS answer - the probe keeps its slot
        local tag = tostring(p or ""):match("^tag=([^|]*)|") or ""
        if pr and tag ~= "pers" then
            A._whereProbe = nil
            local f = found[pr.seed]
            local text = (f and A.WhereText(f)) or "MISSING - not at a post, and not aboard any ship or station of yours"
            log("WHEREIS " .. tostring(pr.name) .. ": " .. text)
            local wt, wb = "WHEREABOUTS - " .. tostring(pr.name), tostring(pr.name) .. ": " .. text .. "."
            -- CLAUDE VOICE-ALL V5 (AGENT-WAYS): your second-in-command answers; the plain line when nobody is seated
            if not (A.VoicePersonnel and A.VoicePersonnel(wt, wb, "normal", "", A.VoicePersonnelBrief(wt))) then
                pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = wt, body = wb, sender = "Fleet Personnel", priority = "normal", cmdid = "" }) end)
            end
        end
        local vacate = {}   -- #133 posts held past their time (relieved after the loop: the seats change)
        for id, occ in pairs(st.seat or {}) do
            local sd = type(occ) == "table" and A.WhereSeed(occ.t)
            local f = sd and found[sd]
            if f then
                local was = occ.wb and occ.wb.st
                f.since = (f.st == "missing") and ((was == "missing" and occ.wb.since) or day()) or nil
                occ.wb, changed = f, true
                local hold = tonumber(A.CORPS_MISSING_HOLD) or 3
                if f.st == "missing" and hold > 0 and (day() - (tonumber(f.since) or day())) >= hold then vacate[#vacate + 1] = { id = id, occ = occ } end
                log(tostring(occ.n) .. ": " .. tostring(A.WhereText(f)))
                if f.st == "missing" and was ~= "missing" then
                    local b = A.CorpsLayout and A.CorpsLayout().byId[id]
                    local title = (A.CorpsTitle and b and A.CorpsTitle(b.rank)) or "Officer"
                    local mt = "MISSING - " .. title .. " " .. tostring(occ.n)
                    local mb = tostring(occ.n) .. " holds " .. (b and b.scope or "a billet") .. ", but is at no post, and is not aboard any ship or"
                        .. " station of yours. Last known in command of the " .. tostring(occ.s or "?") .. ". The post is held until there is word."
                    -- CLAUDE VOICE-ALL V5 (AGENT-WAYS)
                    if not (A.VoicePersonnel and A.VoicePersonnel(mt, mb, "high", "", A.VoicePersonnelBrief(mt))) then
                        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = mt, body = mb, sender = "Fleet Personnel", priority = "high", cmdid = "" }) end)
                    end
                end
            end
        end
        -- #133 a post held past its time is vacated: relieved by the regulations (his senior subordinate takes it ACTING), announced
        for _, v in ipairs(vacate) do
            local b = A.CorpsLayout and A.CorpsLayout().byId[v.id]
            local title = (A.CorpsTitle and b and A.CorpsTitle(b.rank)) or "Officer"
            local since = tostring(v.occ.wb and v.occ.wb.since or "?")
            local res, text = nil, nil
            if A.CorpsRelieveSucceed then res, text = A.CorpsRelieveSucceed(v.id, "missing since day " .. since, "the regulations") end
            if res then
                changed = true
                log("POST VACATED " .. tostring(v.occ.n) .. " - missing since day " .. since .. ", held " .. tostring(A.CORPS_MISSING_HOLD) .. " day(s)")
                local vt = "POST VACATED - " .. title .. " " .. tostring(v.occ.n)
                local vb = tostring(v.occ.n) .. " has been missing since day " .. since .. " - at no post, aboard no ship or station of yours. The"
                        .. " regulations hold a missing officer's post " .. tostring(A.CORPS_MISSING_HOLD) .. " day(s): " .. (b and b.scope or "the post")
                        .. " passes on. " .. tostring(text or "")
                -- CLAUDE VOICE-ALL V5 (AGENT-WAYS)
                if not (A.VoicePersonnel and A.VoicePersonnel(vt, vb, "high", "", A.VoicePersonnelBrief(vt))) then
                    pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = vt, body = vb, sender = "Fleet Personnel", priority = "high", cmdid = "" }) end)
                end
            end
        end
        if changed and A.CorpsSave then A.CorpsSave() end
    end)
end
log("aic_whereabouts.lua loaded")
