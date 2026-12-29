-- aic_emergence_voice.lua - #214 slice A (Claude). Ken 2026-12-11: "it doesn't really feel like the galaxy is Alive ... it looks
-- like a bunch of vanilla things happening". Measured on 1133: 25 AI actors, decisions made and carried out by the engine
-- (AIC LEDGER act=ai_defend_post ... receipt=holds Kingdom End I - BOR Fighter Squadron Hydra) - and the player saw none of it.
-- An act the engine carried out (aic_verbs.lua recordAct, act=true on the event bus) now reaches the player the way the world
-- would tell him: the actor hails him when he is in the same sector; a distant act makes the news. Nothing is invented - the
-- headline is the engine's receipt and the words are the actor's own reason for acting. Fog of war: covert acts (sabotage,
-- rumours, anything not public) are never told; the player's own officers report through their own chain, not here.
-- SETTINGS > SOCIAL > WORLD "Hearing of their acts": HAILS AND NEWS (2) / NEWS ONLY (1) / OFF (0).
AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][EMVOICE] " .. tostring(m)) end end

A.EMVOICE = A.EMVOICE or {}
local V = A.EMVOICE
if V.mode == nil then V.mode = 2 end
V.hailGap = V.hailGap or 90          -- real seconds between two hails, so the comm never floods
V.actorGap = V.actorGap or 1800      -- game seconds before the same actor is heard of again
V.newsPerHour = V.newsPerHour or 6   -- distant acts in the news per real hour
V.stats = V.stats or { hailed = 0, news = 0, quiet = 0 }
V.last = V.last or {}
V.newsTimes = V.newsTimes or {}
V.lastHail = V.lastHail or -1e9
V.told = V.told or {}                -- a deed or an event already told -> game time (live 1137: one Hewa's Twin V event made four
                                     -- news lines, three naming the same squadron - each of its pilots decided on his own)

function A.EmVoiceSetMode(v)
    local n = math.floor(tonumber(v) or 2)
    if n < 0 then n = 0 elseif n > 2 then n = 2 end
    V.mode = n
    return n
end

-- the domains the world can see, and the news desk each goes to; sabotage and rumours are covert and never told
local KIND = { orders = "dyn_military", diplomacy = "dyn_political", council = "dyn_political", appointments = "dyn_political",
    payments = "dyn_economic" }
A.EMVOICE_KIND = KIND
-- VOICE-ALL (Ken 2026-11-07): the actor writes his own hail, from the engine's facts and his own reason; a held or failed call
-- delivers the plain line (aic_voice.lua)
A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.initiative = A.VOICE_FAMILY.initiative or { tier = "person", cat = "diplomacy" }

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- pure: the actor's own reason, or "" when it is no reason a person would give (a default, a fallback, an internal token)
function A.EmVoiceReason(reason, what)
    local r = trim(reason):gsub("[%c]", " ")
    if #r < 8 or r == trim(what) or not r:find(" ", 1, true) then return "" end
    local l = r:lower()
    for _, bad in ipairs({ "fallback", "doctrine", "no active option", "pending clear opportunity", "ev_", "verb", "decision" }) do
        if l:find(bad, 1, true) then return "" end
    end
    if #r >= 96 then r = r:gsub("%s+%S*$", "") .. "..." end   -- the bus clips meta strings at 96: end on a whole word
    r = r:sub(1, 1):upper() .. r:sub(2)
    if not r:find("[%.!?]$") then r = r .. "." end
    return r
end

-- pure: what the engine reports was done, or "" for a bare token ("dispatched", "defend:NCM-460")
function A.EmVoiceDeed(receipt)
    local d = trim(receipt):gsub("[%c]", " ")
    if not d:find(" ", 1, true) or d:lower() == "dispatched" then return "" end
    if #d > 90 then d = d:sub(1, 87):gsub("%s+%S*$", "") .. "..." end
    return d
end

-- pure: where the act goes. ev = the bus event; here = the player's sector name; tg = game seconds; tr = real seconds;
-- -> "hail" | "news" | nil, and why
function A.EmVoiceRoute(ev, here, tg, tr)
    if type(ev) ~= "table" or not ev.act then return nil, "not an act" end
    local f = type(ev.meta) == "table" and ev.meta or {}
    if not f.verb then return nil, "not an actor's act" end
    if V.mode == 0 then return nil, "off" end
    local kind = KIND[tostring(f.domain or "")]
    if not kind then return nil, "covert or private (" .. tostring(f.domain) .. ")" end
    if tostring(f.fac or "") == "player" then return nil, "your own officer - reported through the chain" end
    if ev.vis == "secret" or ev.vis == "faction" then return nil, "not public" end
    if A.EmVoiceDeed(f.receipt) == "" and A.EmVoiceReason(f.reason, ev.what) == "" then return nil, "nothing true to tell" end
    local who = trim(ev.who ~= "" and ev.who or ev.whoName)
    local last = V.last[who]
    if last and tg and (tg - last) < V.actorGap then return nil, "heard from " .. who .. " lately" end
    local deed = A.EmVoiceDeed(f.receipt)
    for _, k in ipairs({ (deed ~= "") and ("deed|" .. deed) or nil, (trim(ev.cause_id) ~= "") and ("cause|" .. trim(ev.cause_id)) or nil }) do
        if V.told[k] and tg and (tg - V.told[k]) < V.actorGap then return nil, "already told (" .. k .. ")" end
    end
    local present = trim(here) ~= "" and trim(ev.where) ~= "" and trim(here):lower() == trim(ev.where):lower()
    if present and V.mode == 2 and (tr - V.lastHail) >= V.hailGap then return "hail", "in your sector" end
    if ev.vis == "local" and not present then return nil, "a local matter, out of sight" end
    local n = 0
    for _, t in ipairs(V.newsTimes) do if tr - t < 3600 then n = n + 1 end end
    if n >= V.newsPerHour then return nil, "the news is full this hour" end
    return "news", present and "in your sector (comm busy)" or "far away"
end

-- pure: the words. -> hail title, hail body, news line
function A.EmVoiceText(ev)
    local f = type(ev.meta) == "table" and ev.meta or {}
    local who = trim(ev.whoName ~= "" and ev.whoName or ev.who)
    local realm = trim(f.facName or "")
    local deed = A.EmVoiceDeed(f.receipt)
    local why = A.EmVoiceReason(f.reason, ev.what)
    local where = trim(ev.where)
    local title = who .. (realm ~= "" and (" - " .. realm) or "")
    local body = (why ~= "" and why or "")
    if deed ~= "" then body = body .. ((body ~= "") and "\n" or "") .. "[" .. deed .. (where ~= "" and (", " .. where) or "") .. ".]" end
    -- live 1136: "X acts in True Sight: Holds True Sight - ANT Pillager Minotaur Raider. To protect the vessel..." - a guard post
    -- receipt ("holds <sector> - <ship>") reads as a sentence; the reason is quoted as the actor's own words
    local by = who .. ((realm ~= "" and not who:find(realm, 1, true)) and (" of " .. realm) or "")   -- 1142: "Council of the Argon Federation", once
    -- 1148 (live 1147: "calls for protection of PIO Segaris Pioneers Defence Platform in Frontier Edge against...." - the deed is
    -- cut at 90 characters, so the shapes below read the whole receipt)
    local full = trim(tostring(f.receipt or "")):gsub("[%c]", " ")
    local hs, hship = full:match("^holds (.-) %- (.+)$")
    local head, lead
    local dn = full:match("^denounces (.+)$")   -- 1142 (#214 slice B): a realm's public denunciation
    local af, as, aship = full:match("^attacks (.-) in (.-) %- (.+)$")   -- 1143 (#214 slice B): an intercept
    local wf, wt, wship = full:match("^withdraws from (.-) to (.-) %- (.+)$")   -- 1144: a withdrawal
    local pst, psec, patt = full:match("^calls for protection of (.-) in (.-) against (.+)$")   -- 1147 (#214 slice C)
    if hs and hship then
        head, lead = by .. " holds " .. hs .. " on their own initiative", hship .. " stands guard there."
    elseif af and aship then
        head, lead = by .. " attacks the hostiles in " .. as .. " on their own initiative", aship .. " goes after the " .. af .. "."
    elseif wf and wship then
        head, lead = by .. " pulls back from " .. wf .. " on their own initiative", wship .. " withdraws to " .. wt .. "."
    elseif pst and patt then
        head, lead = by .. " calls on their realm for protection", "the " .. patt .. " threaten " .. pst .. " in " .. psec .. "."
    elseif dn then
        head, lead = by .. " denounces " .. dn, ""
    else
        head = by .. " acts on their own" .. (where ~= "" and (" in " .. where) or "")
        lead = (deed ~= "") and (deed:sub(1, 1):upper() .. deed:sub(2) .. ".") or ""
    end
    local said = (why ~= "") and ('In their words: "' .. why .. '"') or ""
    local line = head .. ": " .. lead .. ((lead ~= "" and said ~= "") and " " or "") .. said
    return title, body, line
end

-- pure: the message for the voice service - the facts the actor may use, what it means to him, and the plain line
function A.EmVoiceMessage(ev, title, body)
    local f = type(ev.meta) == "table" and ev.meta or {}
    local who = trim(ev.whoName ~= "" and ev.whoName or ev.who)
    local realm, where = trim(f.facName or ""), trim(ev.where)
    local deed, why = A.EmVoiceDeed(f.receipt), A.EmVoiceReason(f.reason, ev.what)
    local role = trim(f.role)
    local facts = { "You are " .. who .. ((role ~= "") and (", " .. role) or "") .. ((realm ~= "") and (" of " .. realm) or "")
        .. ((where ~= "") and (", in " .. where) or "") .. "." }
    -- 1141 (live 1137 hail, Yosulis Gradias Yooses I): "holds S - Ship" read as "I have taken the Phoenix E" - the deed is said
    -- as a sentence, the ship named as his own; and a "gave you no order" fact came back verbatim ("You gave no order, yet I
    -- acted"), so the commander is described by what he is, with no negation to repeat
    local full = trim(tostring(f.receipt or "")):gsub("[%c]", " ")   -- 1148: the whole receipt, not the 90-character deed
    local hs, hship = full:match("^holds (.-) %- (.+)$")
    local af, as, aship = full:match("^attacks (.-) in (.-) %- (.+)$")   -- 1143
    local wf, wt, wship = full:match("^withdraws from (.-) to (.-) %- (.+)$")   -- 1144
    local pst, psec, patt = full:match("^calls for protection of (.-) in (.-) against (.+)$")   -- 1147
    local said = (hs and hship) and ("you hold " .. hs .. " - your own ship, the " .. hship .. ", stands guard there")
        or ((pst and patt) and ("you called on your realm for warships to protect your station, " .. pst .. ", in " .. psec
            .. ", from the " .. patt .. " - whether any come is your realm's decision"))
        or ((af and aship) and ("you sent your own ship, the " .. aship .. ", against the " .. af .. " in " .. as))
        or ((wf and wship) and ("you pulled your own ship, the " .. wship .. ", out of " .. wf .. " to " .. wt)) or deed
    if said ~= "" then facts[#facts + 1] = "What you have just done on your own initiative" .. ((tostring(f.domain) == "orders")
        and " (your ships carry it out now)" or "") .. ": " .. said .. "." end
    if why ~= "" then facts[#facts + 1] = "Why you did it, in your own words: " .. why end
    facts[#facts + 1] = "The commander you are calling is in " .. ((where ~= "") and where or "your sector")
        .. " too: an independent commander with his own fleet, a neighbour you are telling, not your superior."
    return {
        family = "initiative",
        speaker = { token = (trim(f.tok) ~= "") and trim(f.tok) or nil, name = who, role = (role ~= "") and role or "captain",
            faction = (realm ~= "") and realm or trim(f.fac) },
        facts = facts,
        brief = "You acted on your own because this matters to you. Call the commander, who is in your sector, and tell him what"
            .. " you did and why, as yourself, in one to three sentences - a warning, a boast, a request to keep clear, whatever you"
            .. " would say. Promise nothing and claim nothing beyond these facts.",
        plain = { title = title, body = body, sender = who },
        record = (hs and hship) and ("Holds " .. hs .. "; the " .. hship .. " stands guard there.")   -- 1141: a sentence, not the receipt
            or ((af and aship) and ("Sent the " .. aship .. " against the " .. af .. " in " .. as .. "."))   -- 1143
            or ((wf and wship) and ("Pulled the " .. wship .. " out of " .. wf .. " to " .. wt .. "."))   -- 1144
            or ((pst and patt) and ("Called on the realm to protect " .. pst .. " from the " .. patt .. "."))   -- 1147
            or ((deed ~= "") and (deed .. ((where ~= "") and (", " .. where) or "") .. ".") or nil),
        sender = who,
        priority = "normal",
        key = "init|" .. who .. "|" .. deed,
    }
end

local function playerSector()
    local ok, s = pcall(function()
        local C = require("ffi").C
        local pid = ConvertStringTo64Bit(tostring(C.GetPlayerObjectID()))
        return GetComponentData(pid, "sector")
    end)
    return (ok and type(s) == "string") and s or ""
end
local function gameNow() return (type(GetCurTime) == "function" and tonumber(GetCurTime())) or 0 end
local function realNow() return (type(GetCurRealTime) == "function" and tonumber(GetCurRealTime())) or 0 end

function A.EmVoiceOnAct(ev)
    local tg, tr = gameNow(), realNow()
    local route, why = A.EmVoiceRoute(ev, playerSector(), tg, tr)
    if not route then
        V.stats.quiet = V.stats.quiet + 1
        if ev and type(ev.meta) == "table" and ev.meta.verb then log("quiet: " .. tostring(ev and ev.whoName) .. " " .. tostring(ev and ev.meta and ev.meta.verb) .. " - " .. tostring(why)) end
        return nil, why
    end
    local f = ev.meta
    if f.fac and f.fac ~= "" and A.FacDisplay then
        local okn, nm = pcall(A.FacDisplay, nil, f.fac, "")
        if okn and type(nm) == "string" then f.facName = nm end
    end
    local title, body, line = A.EmVoiceText(ev)
    local who = trim(ev.who ~= "" and ev.who or ev.whoName)
    V.last[who] = tg
    local deedK = A.EmVoiceDeed(f.receipt)
    if deedK ~= "" then V.told["deed|" .. deedK] = tg end
    if trim(ev.cause_id) ~= "" then V.told["cause|" .. trim(ev.cause_id)] = tg end
    if route == "hail" then
        V.lastHail = tr
        V.stats.hailed = V.stats.hailed + 1
        local msg = A.EmVoiceMessage(ev, title, body)
        if type(A.Voice) == "function" then A.Voice(msg) end
        log("HAIL from " .. title .. " (" .. why .. "): " .. body:gsub("\n", " | "))
    else
        V.newsTimes[#V.newsTimes + 1] = tr
        while #V.newsTimes > 12 do table.remove(V.newsTimes, 1) end
        V.stats.news = V.stats.news + 1
        if type(A.AddWorldEvent) == "function" then
            A._worldEvents = A.AddWorldEvent(A._worldEvents or {}, KIND[f.domain], trim(f.fac), "", line,
                (A.GameDay and A.GameDay()) or 0, { u = "initiative", vis = "public", i = 6, ap = "all", sec = trim(ev.where) })
        end
        log("NEWS (" .. why .. "): " .. line)
    end
    return route, why
end

function A.EmVoiceBind()
    if V.bound then return true end
    if type(rawget(A, "BusSubscribe")) ~= "function" then return false end
    V.bound = A.BusSubscribe("emergence_voice", { actsOnly = true }, function(ev) pcall(A.EmVoiceOnAct, ev) end) == true
    return V.bound
end
A.EmVoiceBind()
if RegisterEvent then
    -- a mod reset gives the bus a new state and no subscribers: hear the acts again
    RegisterEvent("AIChat.poll", function()
        local S = A._eventBus
        if not (type(S) == "table" and type(S.subs) == "table" and S.subs.emergence_voice) then V.bound = false; A.EmVoiceBind() end
    end)
end

log("aic_emergence_voice.lua loaded")
