-- aic_lossarc.lua - LOSS-ARC-1 (Ken 2026-11-12, after a ship of his was lost in a test session: "since war is part of the game and
-- the mod, what does the mod learn from the ship loss ... how does my faction, my officers, and the rest of the world experience
-- that loss" / "build it, test it, keep it logged"). CLAUDE (Codex paused). Ledger LOSS-ARC-1: a loss is a story in four beats -
-- THE HOUR, THE DAY, THE LESSON, THE WORLD. This file is built beat by beat.
--
-- BEAT 3, THE LESSON (568): the fleet remembers where it bled. What existed: every ship of yours destroyed is kept in the loss log
-- (aic_search.lua A._mia.losses: ship, sector, who commanded, the hour) - and nothing read it when an officer planned. The Spear of
-- the Patriarch was lost in Hatikvah's Choice I; an hour later any officer would have planned a move there with nothing said.
-- Now an officer's own plan review is told the sectors where a ship of ours was lost within the remembered span, newest first,
-- and to keep a lone ship out of them unless the mission needs it (go around, go in company, or say why).
-- Honest limit: the game picks the route between sectors; the officer decides where to go and whether to go alone.
-- SETTINGS > MILITARY > ORDERS "Officers remember where ships were lost" 12 HOURS* / 3 HOURS / 48 HOURS / OFF
-- (m_lossWarn -> A.LOSSARC.warnHours 12 / 3 / 48 / 0). No model call of its own. Gate: lossarcgate. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LOSSARC] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end

A.LOSSARC = A.LOSSARC or {}
if A.LOSSARC.warnHours == nil then A.LOSSARC.warnHours = 12 end
A.LOSSARC_K = { sectors = 4 }   -- at most this many sectors named in one briefing

-- ---------------------------------------------------------------- pure (lossarcgate)
local function ago(h)
    h = math.floor(tonumber(h) or 0)
    if h <= 0 then return "within the hour" end
    return h .. ((h == 1) and " hour ago" or " hours ago")
end
-- the sectors where a ship of ours was lost within `hours` (the loss log's clock is game hours), newest loss first, one row per
-- sector with every ship lost there. -> { { sector, ships = { names }, h = hours since the newest loss there } }
function A.LossSectors(losses, hourNow, hours, max)
    local out, by = {}, {}
    hours, hourNow, max = tonumber(hours) or 0, tonumber(hourNow) or 0, tonumber(max) or A.LOSSARC_K.sectors
    if hours <= 0 then return out end
    for i = #(type(losses) == "table" and losses or {}), 1, -1 do
        local e = losses[i]
        local sec = type(e) == "table" and s(e.sector) or ""
        local age = type(e) == "table" and (hourNow - (tonumber(e.d) or -1e9)) or 1e9
        if sec ~= "" and sec ~= "?" and age >= 0 and age <= hours then
            local row = by[sec]
            if not row then
                if #out < max then
                    row = { sector = sec, ships = {}, h = age }
                    by[sec] = row
                    out[#out + 1] = row
                end
            end
            if row and s(e.ship) ~= "" then
                local dup = false
                for _, n in ipairs(row.ships) do if n == s(e.ship) then dup = true end end
                if not dup and #row.ships < 3 then row.ships[#row.ships + 1] = s(e.ship) end
            end
        end
    end
    return out
end
-- the lines an officer's plan review reads ("" when the log holds nothing recent, so the briefing is the old text)
function A.LossWarnBlock(losses, hourNow, hours, here)
    local rows = A.LossSectors(losses, hourNow, hours)
    if #rows == 0 then return "" end
    local parts = {}
    for _, r in ipairs(rows) do
        parts[#parts + 1] = r.sector .. " (" .. ((#r.ships > 0) and table.concat(r.ships, ", ") or "a ship of ours") .. " lost " .. ago(r.h) .. ")"
            .. ((s(here) ~= "" and s(here) == r.sector) and " - YOU ARE THERE NOW" or "")
    end
    return "\nWHERE WE LOST SHIPS RECENTLY (the Commander's loss log - engine facts): " .. table.concat(parts, "; ")
        .. ". Whatever killed them may still be there. Do not send a lone ship into one of these sectors, or leave one alone in it,"
        .. " unless the mission cannot be done otherwise: go around, go in company, or keep clear - and say in \"say\" which you chose."
end

-- ---------------------------------------------------------------- live
-- the plan review's question (aic_mode_plans.lua plans.situation): here = the reviewing officer's own sector
function A.LossWarnNow(here)
    local hours = tonumber(A.LOSSARC.warnHours) or 0
    if hours <= 0 then return "" end
    local losses = (type(A._mia) == "table" and type(A._mia.losses) == "table") and A._mia.losses or {}
    local hourNow = 0
    pcall(function() hourNow = (A.GameDay and tonumber(A.GameDay())) or 0 end)
    local ok, block = pcall(A.LossWarnBlock, losses, hourNow, hours, here)
    if not ok then log("warn block failed: " .. s(block)); return "" end
    return block
end

-- ================================================================ BEAT 1, THE HOUR (571)
-- When a ship is lost and its officer is alive in a suit, the commander's senior officer makes ONE call: what was lost, who is
-- adrift and where, what was there, which ships of ours are there now - and asks whether to send a ship in and which. The decision
-- is the commander's, spoken in the conversation the call opens (Ken 2026-11-10: decisions happen in conversation, not buttons).
-- SETTINGS > MILITARY > ORDERS "A loss with a survivor is told by" ONE CALL FROM YOUR SENIOR OFFICER* / SEPARATE NOTICES
-- (m_lossCall -> A.LOSSARC.call 1 / 0).
if A.LOSSARC.call == nil then A.LOSSARC.call = 1 end

local function cap(t) t = s(t); return t:sub(1, 1):upper() .. t:sub(2) end
-- pure: our ships in that sector now, by name (never the lost ship, never a space suit), at most max
function A.LossShipsThere(list, sector, lost, max)
    local out = {}
    max = tonumber(max) or 4
    for _, e in ipairs(type(list) == "table" and list or {}) do
        local nm = type(e) == "table" and s(e.name) or ""
        if #out < max and nm ~= "" and s(e.sector) == s(sector) and s(sector) ~= "" and nm ~= s(lost)
           and not nm:lower():find("suit", 1, true) then
            out[#out + 1] = nm .. " (" .. s(e.id) .. ")"
        end
    end
    return out
end
-- pure (573): who brought it down, as the loss log holds it ({ by = the owner, byship = the ship }); "" when the engine named nobody
function A.LossKiller(e)
    if type(e) ~= "table" or s(e.by) == "" then return "" end
    if s(e.byship) ~= "" and s(e.byship) ~= s(e.by) then return " to " .. s(e.byship) .. " (" .. s(e.by) .. ")" end
    return " to a ship of " .. s(e.by)
end
-- pure: the call. m = the MIA record { name, ship, sector, suit, hostn, female }; near = LossShipsThere; loss = the loss log
-- entry for that ship (573: who brought it down) -> facts, title, plain body
-- RELIEF-3 RESCUE (779, Codex's A.RescueState(seed) -> { state, ship, shipName, reason, nonce }): what the duty officer already
-- did about the survivor decides how the call ends - a ship on its way is TOLD, never asked; ASK ME names the one craft that can go;
-- danger, no craft or a called-off pick-up are said as they are and the choice goes back to the Commander. No state: as before.
-- 782 (Codex's merged-tree replay on bf9c6805): an ASK ME offer that was declined, ran out or could no longer go issued NO order,
-- yet the reopened report said the craft was sent and called off and asked to send one "again". Those say nothing was sent and
-- hand the rescue back to the Commander's own orders (no approval is bound to them); "sent and stopped" is kept for a pick-up that
-- really was dispatched. Matched on the state or, where the state is the generic one, on its recorded reason.
local NOT_SENT = {   -- in order: the first match wins
    { "declin", "the %s could have gone, and you said not to send it" }, { "refus", "the %s could have gone, and you said not to send it" },
    { "expir", "the %s could have gone, but the offer ran out before it was answered" },
    { "unavail", "the %s was offered, but it can no longer go" }, { "stale", "the %s was offered, but it can no longer go" },
}
local function notSent(st, nm)
    local state, why = s(st.state):lower(), s(st.reason):lower()
    if state == "dispatched" or state == "asked" or state == "too_hot" or state == "no_craft" then return nil end
    for _, r in ipairs(NOT_SENT) do
        if state:find(r[1], 1, true) or ((state == "interrupted" or state == "stopped") and why:find(r[1], 1, true)) then
            return string.format(r[2], nm)
        end
    end
    if st.dispatched == false then return "the " .. nm .. " was never sent" end
end
local function rescueWords(st, who, name)
    if type(st) ~= "table" then return nil end
    local nm = s(st.shipName) ~= "" and s(st.shipName) or "a ship of ours"
    local tag = (s(st.ship) ~= "") and (" (" .. s(st.ship) .. ")") or ""
    local why = s(st.reason):gsub("_", " ")
    local rec = (why ~= "") and (" The record says: " .. why .. ".") or ""
    -- the survivor as the subject of a sentence: the name, else she / he (never "Him is still adrift")
    local subj = (s(name) ~= "") and s(name) or ((who == "her") and "she" or "he")
    local ns = notSent(st, nm)
    if ns then
        return { fact = "No ship was sent for " .. who .. ": " .. ns .. ". " .. cap(subj) .. " is still adrift.",
                 ask = "You are calling the Commander to tell him that nothing has been sent and " .. subj .. " is still adrift. He can"
                     .. " order a rescue himself; do not ask him to approve a ship.",
                 tail = "No ship has been sent - " .. subj .. " is still adrift. Order a rescue yourself if you want one.",
                 brief = "say what happened and what you know of the danger there, and that no ship has been sent - the survivor is still"
                     .. " adrift and he can order a rescue himself. Do not ask him to approve a ship." }
    end
    if st.state == "dispatched" then
        return { fact = "The " .. nm .. tag .. " has been sent to pick " .. who .. " up - the nearest of our ships with a free dock, sent at once under standing orders.",
                 ask = "You are calling the Commander to TELL him this. Do not ask whether to send a ship: one is already on its way.",
                 tail = "The " .. nm .. " is already on its way to pick " .. who .. " up.",
                 brief = "say what happened and what you know of the danger there, and tell him the ship already on its way to pick the survivor up. Do not ask him to send one." }
    elseif st.state == "asked" then
        return { fact = "The " .. nm .. tag .. " is near, free and can take " .. who .. " aboard. Nothing has been sent yet.",
                 ask = "You are calling the Commander to ASK him one thing: shall the " .. nm .. " go for " .. who .. "? If he says yes it goes at once; if not, nothing is sent.",
                 tail = "The " .. nm .. " can reach " .. who .. ". Shall I send it?",
                 brief = "say what happened and what you know of the danger there, then ask him plainly whether to send the one ship that can take the survivor aboard. The decision is his.",
                 offer = true,
                 -- 781: a WRITTEN message cannot carry his yes (only an accepted call binds the offer), so it never asks
                 wask = "You are writing to the Commander: tell him which ship can take " .. who .. " aboard and that nothing has been sent. It goes only if he orders it in himself; do not ask him to reply.",
                 wtail = "The " .. nm .. " can reach " .. who .. ". Nothing has been sent - order it in yourself if you want it to go.",
                 wbrief = "say what happened and what you know of the danger there, and which ship can take the survivor aboard. Nothing has been sent; it goes only if he orders it himself. Do not ask him to reply to this message." }
    elseif st.state == "too_hot" then
        return { fact = "No ship was sent: it is too dangerous to reach " .. who .. " now." .. rec,
                 ask = "You are calling the Commander to tell him and to ASK whether he wants to risk a ship anyway, and which one.",
                 tail = "No ship was sent - it is too dangerous to reach " .. who .. " now. Do you want to risk one anyway, and which?" }
    elseif st.state == "no_craft" then
        return { fact = "No ship of ours in reach can take " .. who .. " aboard - none is free with a working dock and room." .. rec,
                 ask = "You are calling the Commander to tell him and to ASK whether to send a ship from elsewhere, and which one.",
                 tail = "No ship of ours nearby can take " .. who .. " aboard. Do you want one sent from elsewhere?" }
    elseif st.state == "interrupted" or st.state == "stopped" then   -- only a pick-up that really was dispatched (notSent above)
        return { fact = "The " .. nm .. tag .. " was sent but the pick-up was called off before it reached " .. who .. "." .. rec .. " " .. cap(subj) .. " is still adrift.",
                 ask = "You are calling the Commander to tell him and to ASK whether to send a ship again, and which one.",
                 tail = "The pick-up by the " .. nm .. " was called off and " .. subj .. " is still adrift. Do you want a ship sent again?" }
    end
    return nil
end
function A.LossCallText(m, near, loss, rescue, written)
    m, near = type(m) == "table" and m or {}, type(near) == "table" and near or {}
    local killer = A.LossKiller(loss)
    local who = m.female and "her" or "him"
    local n = tonumber(m.hostn)
    local hostile = (n and n > 0) and (n .. " hostile ship" .. ((n == 1) and " was" or "s were") .. " in the sector when it happened")
        or (n == 0 and "no hostile ship was in the sector when it happened") or "what was in the sector when it happened is not known"
    local ours = (#near > 0) and ("Ships of ours in " .. s(m.sector) .. " now: " .. table.concat(near, ", ") .. ".")
        or ("No ship of ours is in " .. s(m.sector) .. " now.")
    local rw = rescueWords(rescue, who, m.name)
    if rw and written and rw.wtail then   -- 781: written, the offer cannot be answered - tell, never ask
        rw = { fact = rw.fact, ask = rw.wask, tail = rw.wtail, brief = rw.wbrief, offer = false }
    end
    local facts = {
        "The " .. s(m.ship) .. " was lost in " .. s(m.sector) .. killer .. ".",
        s(m.name) .. ", who commanded it, ejected and is alive in a space suit (" .. s(m.suit) .. "), adrift in " .. s(m.sector) .. ".",
        cap(hostile) .. ".",
        ours,
    }
    if rw then
        facts[#facts + 1] = rw.fact
        facts[#facts + 1] = rw.ask
    else
        facts[#facts + 1] = "A ship sent there can search for " .. who .. " and pick " .. who .. " up, and it flies into whatever is there."
            .. " You do not send one on your own authority: it is the Commander's decision."
        facts[#facts + 1] = "You are calling the Commander to tell him this and to ASK him: does he want a ship sent in for " .. s(m.name) .. ", and which one."
    end
    local title = "SHIP LOST - " .. s(m.ship) .. " - " .. s(m.name) .. " adrift"
    local body = "The " .. s(m.ship) .. " was lost in " .. s(m.sector) .. killer .. ". " .. s(m.name) .. " ejected and is alive in a space suit ("
        .. s(m.suit) .. "). " .. cap(hostile) .. ". " .. ours .. " " .. (rw and rw.tail or ("Do you want a ship sent in for " .. who .. ", and which?"))
    return facts, title, body, rw
end
-- pure: the newest officer still adrift on the MIA register (the RUN NOW trigger's subject), or nil
function A.LossNewestAdrift(list)
    for i = #(type(list) == "table" and list or {}), 1, -1 do
        if type(list[i]) == "table" and list[i].state == "adrift" then return list[i] end
    end
    return nil
end

-- live: the commander's senior officer with the ship he is aboard -> { token, seed, id, ship, name, role, label } or nil
local function senior()
    local sp = A.VoiceSeniorOfficer and A.VoiceSeniorOfficer() or nil
    if type(sp) ~= "table" or s(sp.token) == "" then return nil end
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if s(o.token) == s(sp.token) and s(o.id) ~= "" and s(o.seed):match("^%-?%d+$") then
            local rank = (A.StoryRankTitle and A.StoryRankTitle(sp.token)) or ""
            if A.RankSenderTitle then rank = A.RankSenderTitle(sp.token, rank) end   -- 591 signed by the one rule
            return { token = s(sp.token), seed = s(o.seed), id = s(o.id), ship = s(o.ship), name = s(sp.name), role = s(sp.role),
                     label = ((rank ~= "") and (rank .. " ") or "") .. s(sp.name) }
        end
    end
    return nil
end
-- live: make the call. true = this call tells it (the caller sends no separate ADRIFT notice)
function A.LossCall(m, again)
    if tonumber(A.LOSSARC.call) == 0 or type(m) ~= "table" or m.reach == false then return false end
    local sen = senior()
    if not sen then return false end
    local list = {}
    pcall(function() list = (A.OwnShipList and A.OwnShipList()) or {} end)
    local loss   -- 573: the loss log's entry for this ship (who brought it down)
    for _, x in ipairs((type(A._mia) == "table" and type(A._mia.losses) == "table") and A._mia.losses or {}) do
        if type(x) == "table" and s(x.ship) == s(m.ship) and s(x.sector) == s(m.sector) then loss = x end
    end
    local rst   -- RELIEF-3: what the duty officer did about this survivor (nil until Codex's backend answers)
    if A.RescueState then local okR, r = pcall(A.RescueState, s(m.seed)); if okR and type(r) == "table" then rst = r end end
    -- 781: only an accepted CALL can carry the Commander's yes; a written message (calls off, or no call service) never asks
    local written = not (A.REPORT_BY_CALL == true and A.OfficerCallOffer ~= nil)
    local facts, title, body, rw = A.LossCallText(m, A.LossShipsThere(list, m.sector, m.ship), loss, rst, written)
    -- ASK ME: the call carries the one offer it asks about, so the Commander's yes in this channel approves exactly that rescue
    local rescueOffer = (rw and rw.offer and rst and s(rst.nonce) ~= "") and { seed = s(m.seed), nonce = rst.nonce } or nil
    -- CLAUDE (Codex paused) 616 UI-CANVAS-19: the loss file keeps who told the Commander and the record of what was said
    if loss and not again and s(loss.callBy) == "" then
        loss.callBy, loss.call = sen.label, (s(body):match("^(.-)\n\nOn record: ") or s(body)):sub(1, 400)
        if A.MiaSave then pcall(A.MiaSave) end
    end
    -- CODEX RELIEF-3: a queued rescue offer keeps two copies of this same recorded loss.
    local fallback
    if rescueOffer then
        local _, _, past = A.LossCallText(m, A.LossShipsThere(list, m.sector, m.ship), loss, rst, true)
        fallback = "Earlier report: " .. past
    end
    local function deliver(t, text, voiced)
        -- a call is spoken, and its words open the conversation: the "On record" line stays with the written message
        local spoken = s(text):match("^(.-)\n\nOn record: ") or s(text)
        local offered = A.REPORT_BY_CALL == true and A.OfficerCallOffer and A.OfficerCallOffer({ seed = sen.seed, cmdid = sen.id, text = spoken,
            title = s(t), who = sen.label, post = sen.ship, urgent = true, prioritykey = "loss:" .. s(m.seed) .. (again and ":again" or ""),
            rescue = rescueOffer, fallbackText = fallback })
        if not offered and AddUITriggeredEvent then
            pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = s(t), body = fallback or s(text), sender = sen.label, priority = "high", cmdid = sen.id })
        end
        log("LOSS CALL " .. s(m.ship) .. " / " .. s(m.name) .. " adrift in " .. s(m.sector) .. ": " .. sen.label .. " tells the Commander ("
            .. (offered and "a call" or "a message") .. (voiced and ", in his own words" or ", plain") .. ")")
    end
    A.VOICE_FAMILY = A.VOICE_FAMILY or {}
    A.VOICE_FAMILY.loss_call = A.VOICE_FAMILY.loss_call or { tier = "report" }
    if A.Voice and not (rst and rst.state == "asked") then
        local ok, sent = pcall(A.Voice, { family = "loss_call", speaker = { token = sen.token, name = sen.name, role = sen.role, officer = true },
            facts = facts, brief = "A ship of the commander's has just been lost and its officer is adrift in a space suit. You are calling the"
                .. " commander: " .. ((rw and rw.brief) or ("say what happened and what you know of the danger there, then ask him plainly whether to send a ship in and"
                .. " which. The decision is his - do not make it for him.")),
            plain = { title = title, body = body, sender = sen.label }, record = body, sender = sen.label, priority = "high", cmdid = sen.id,
            key = "losscall|" .. s(m.seed) .. "|" .. s(m.d) .. (again and ("|" .. s(again)) or ""), deliver = deliver })
        if ok and sent then return true end
    end
    deliver(title, body, false)
    return true
end
-- DEBUG RUN NOW (behind Test commands): the newest officer still adrift is told again - the real record, a forced schedule
A._lossAgain = A._lossAgain or 0
function A.LossCallAgain()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if tonumber(A.LOSSARC.call) == 0 then return false, "A loss with a survivor is told by SEPARATE NOTICES (SETTINGS > MILITARY > ORDERS)" end
    local m = A.LossNewestAdrift(type(A._mia) == "table" and A._mia.list or {})
    if not m then return false, "nobody is adrift on the register" end
    A._lossAgain = A._lossAgain + 1
    local ok = A.LossCall(m, A._lossAgain)
    return ok, ok and ("the call about " .. s(m.name) .. " is being made again") or "no senior officer is seated to make the call"
end

-- ================================================================ BEAT 2, THE DAY (572)
-- A ship lost while flying a mission one of your officers gave is ANSWERED FOR: the officer who gave the order gives a statement
-- to a board of inquiry sat by their own superior, who returns one finding with its reason (the existing board, aic_board.lua
-- #700 - until now it sat only for friendly fire or three ships lost in one fight). The evidence is the engine's: the order as
-- given and how long before the loss, what was in the sector moments after, whether another ship of ours was there, whether the
-- loss log already showed a loss there. Your own orders are never heard - you are the Commander. After the finding the officers
-- who serve under the one heard know what was lost and what the board found, and their morale lifts a little: it was answered for.
-- SETTINGS > MILITARY > HONOURS AND JUSTICE "A ship lost on an officer's order" A BOARD HEARS IT* / NO HEARING
-- (m_lossBoard -> A.LOSSARC.board 1 / 0). Cost: the board's own two calls, at the board's own pace.
if A.LOSSARC.board == nil then A.LOSSARC.board = 1 end
A.LOSSARC_K.order = 220    -- characters of the order quoted in the evidence
A.LOSSARC_K.mates = 4      -- officers under the one heard who are told of the finding
A.LOSS_ORDER_KIND = "a ship lost on an officer's order"

local function before(h)
    h = math.floor(tonumber(h) or 0)
    if h <= 0 then return "within the hour before" end
    return h .. ((h == 1) and " hour before" or " hours before")
end
local function minutes(m)
    m = math.floor(tonumber(m) or 0)
    if m < 1 then return "less than a minute" end
    if m >= 120 then return math.floor(m / 60) .. " hours" end
    return m .. ((m == 1) and " minute" or " minutes")
end
local function tokOf(seed) return "npc" .. s(seed):gsub("%-", "m") end
-- pure: an order as it is quoted to a board - one line, no bracketed notes, no double quotes, bounded
function A.LossOrderQuote(text, max)
    local t = s(text)
    -- 582 (live 580: the board was shown 'OPERATION ... // patrol in Argon Prime SITUATION RIGHT NOW: ... 0 hostile ship(s) present'
    -- and found "intel showing no hostiles"): a stored plan is 'OPERATION <name> (<kind>) // <the mission> ...' - the mission
    -- line is the order; the situation block and the phase list that may follow are the planner's notes, not the order
    local mission = t:match("^%s*OPERATION [^/]- // (.*)$")
    if mission and mission ~= "" then t = mission end
    for _, stop in ipairs({ "SITUATION RIGHT NOW", "YOUR FORCE RIGHT NOW", " Phase 1", " PHASE 1" }) do
        local a = t:find(stop, 1, true)
        if a and a > 1 then t = t:sub(1, a - 1) end
    end
    t = t:gsub("%s*%b[]", ""):gsub("%s+", " "):gsub('"', "'"):gsub("^%s+", ""):gsub("%s+$", "")
    max = tonumber(max) or A.LOSSARC_K.order
    if #t > max then t = t:sub(1, max):gsub("%s+%S*$", "") .. "..." end
    return t
end
-- pure: hours between this loss and the nearest EARLIER loss of ours in the same sector (entries before it on the log), within
-- the span officers are told about - the danger was on the log while the order stood. nil = none
function A.LossEarlier(losses, e, hours)
    local best
    hours = tonumber(hours) or 0
    for _, x in ipairs(type(losses) == "table" and losses or {}) do
        if x == e then break end
        if type(x) == "table" and s(x.sector) ~= "" and s(x.sector) == s(e.sector) then
            local age = (tonumber(e.d) or 0) - (tonumber(x.d) or -1e9)
            if age >= 0 and age <= hours and (not best or age < best) then best = age end
        end
    end
    return best
end
-- pure: what a board hears when a ship was lost on an officer's order -> kind, evidence (nil = no officer's order on record).
-- e = the loss log entry { ship, name, sector, from, order, omin, hostn, ours }; earlier = LossEarlier (false = not said);
-- the giver is named, never "you": the same words are read by the officer heard and by the officer who sits
function A.LossOrderEvidence(e, earlier, giver)
    if type(e) ~= "table" or s(e.from) == "" or s(e.from) == "player" or s(e.order) == "" or s(giver) == "" then return nil end
    local n, ours, om = tonumber(e.hostn), tonumber(e.ours), tonumber(e.omin)
    local t = "the " .. s(e.ship) .. ((s(e.name) ~= "") and (" under " .. s(e.name)) or "") .. " was lost in " .. s(e.sector) .. A.LossKiller(e)
        .. ((om and om >= 0) and (", " .. minutes(om) .. " after " .. s(giver) .. " gave them this order")
            or (", while flying this order from " .. s(giver)))
        .. ': "' .. A.LossOrderQuote(e.order) .. '"'
        -- 582 (live 580: the order in force was "patrol in Argon Prime" - the ship was lost elsewhere, before it could comply)
        .. ((s(e.sector) ~= "" and not A.LossOrderQuote(e.order):lower():find(s(e.sector):lower(), 1, true))
            and (" - an order that does not name " .. s(e.sector) .. ", where the ship was lost") or "")
        .. "; " .. (((n and n > 0) and (n .. " hostile ship" .. ((n == 1) and " was" or "s were") .. " in that sector moments after"))
            or (n == 0 and "no hostile ship was in that sector moments after") or "what was in that sector is not on record")
        .. "; " .. (((ours and ours > 0) and (ours .. " other ship" .. ((ours == 1) and " of ours was" or "s of ours were") .. " there"))
            or (ours == 0 and "no other ship of ours was there") or "whether other ships of ours were there is not on record")
    if earlier ~= false then
        t = t .. "; " .. (tonumber(earlier) and ("the loss log already showed a ship of ours lost in that sector " .. before(earlier))
            or "the loss log showed no earlier loss of ours in that sector")
    end
    return A.LOSS_ORDER_KIND, t
end
-- pure (574): is this the chain's own marker for a named-ship order passed down? (aic_mandate.lua writes "for <ship> <id> itself")
-- 576: both marks, read from the code that writes them - ChainTargetShip "for <ship> <id> itself", AuthChainStep "... - for <ship> <id>"
function A.LossOrderRelayed(text, id, ship)
    if s(id) == "" then return false end
    local t = s(text)
    if t:find(s(id) .. " itself", 1, true) then return true end
    if s(ship) ~= "" and t:find("for " .. s(ship) .. " " .. s(id), 1, true) then return true end
    return t:find("for " .. s(id), 1, true) ~= nil
end
-- pure: the hearing BoardConvene takes, or nil and why. giver = the Corps officer whose order it was { seed, name, ship }
function A.LossInquiryPacket(e, giver, earlier)
    if tonumber(A.LOSSARC.board) == 0 then return nil, "hearings on a lost ship are OFF" end
    if type(e) ~= "table" or s(e.id) == "" then return nil, "no loss on record" end
    if s(e.seed) == "" then return nil, "no officer of yours commanded the lost ship" end
    if s(e.from) == "player" then return nil, "the order was the Commander's own" end
    if s(e.from) == "" or s(e.order) == "" then return nil, "the ship flew no officer's order" end
    if type(giver) ~= "table" or not s(giver.seed):match("^%-?%d+$") or s(giver.seed) == "0"
        or (A.CorpsOutsideNavy and A.CorpsOutsideNavy("npc" .. s(giver.seed):gsub("%-", "m"))) then
        return nil, "whoever gave the order is not an officer of the Corps"
    end
    if s(giver.seed) == s(e.seed) then return nil, "the order was the lost officer's own" end
    -- 573/574: an order the chain passed down for this very ship ("... for <ship> <id> itself") was decided above the officer who
    -- handed it on; hearing the relay would put the Commander's own order before a board. The mark is set from the FULL order text
    -- by the after-loss scan (LossOrderRelayed) - an id an officer wrote into his own order is not that mark.
    if e.relay then return nil, "the order named this ship and was passed down as given" end
    local kind, ev = A.LossOrderEvidence(e, earlier, giver.name)
    if not kind then return nil, "nothing on record to put before a board" end
    return { id = "order:" .. s(e.id) .. ":" .. s(e.d), kind = kind, seed = s(giver.seed), who = s(giver.name), ship = s(giver.ship),
             cmdr = "", evidence = ev, hour = tonumber(e.d) or 0 }
end
-- pure: what the officers under the one heard carry on their record once the board has found
function A.LossMatesFact(e, h, f)
    local what = (type(e) == "table" and s(e.ship) ~= "")
        and ("The " .. s(e.ship) .. ((s(e.name) ~= "") and (" under " .. s(e.name)) or "") .. " was lost in " .. s(e.sector))
        or "A ship was lost"
    return "[loss] " .. what .. " on an order from " .. s(h.who) .. ", whom you serve under. A board under "
        .. s(h.boardName or "a senior officer") .. " heard " .. s(h.who) .. " and found: " .. s(f.finding) .. " - " .. s(f.reason)
        .. " What you make of the order and of the finding is your own."
end
-- pure: what the officer who lost the ship carries, if alive, once the board has found on the order they flew
function A.LossSurvivorFact(e, h, f)
    return "[loss] You lost the " .. s(e.ship) .. " in " .. s(e.sector) .. " flying an order from " .. s(h.who) .. ". A board under "
        .. s(h.boardName or "a senior officer") .. " heard " .. s(h.who) .. " on that order and found: " .. s(f.finding) .. " - " .. s(f.reason)
        .. " What you make of the order and of the finding is your own."
end
-- pure: the officers who serve directly under the one heard (never the one heard, never the lost officer), at most max
function A.LossMates(st, giverTok, lostTok, max)
    local out = {}
    if type(st) ~= "table" or type(st.by) ~= "table" or not A.CorpsReportsTo then return out end
    local billet = st.by[s(giverTok)]
    if not billet then return out end
    max = tonumber(max) or A.LOSSARC_K.mates
    for _, r in ipairs(A.CorpsReportsTo(st, billet)) do
        local t = type(r.occ) == "table" and s(r.occ.t) or ""
        if t ~= "" and t ~= s(giverTok) and t ~= s(lostTok) and #out < max then out[#out + 1] = { token = t, name = s(r.occ.n) } end
    end
    return out
end
-- pure: the after-loss scan's fields; the order text rides last and may hold any character
function A.LossScanParse(param)
    local raw = s(param)
    local p = {}
    for pair in raw:gsub("|mtext=.*$", ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then p[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    p.mtext = raw:match("|mtext=(.*)$") or ""
    return p
end

-- live: the after-loss scan (md Corps_officer_eva, 8 s after the loss) completes the loss log entry and convenes the hearing
function A.LossAfterScan(param)
    local p = A.LossScanParse(param)
    if s(p.id) == "" then return false, "no ship" end
    local L = (type(A._mia) == "table" and type(A._mia.losses) == "table") and A._mia.losses or {}
    local e
    for i = #L, 1, -1 do if type(L[i]) == "table" and s(L[i].id) == s(p.id) then e = L[i]; break end end
    if not e then return false, "the loss is not on the log" end
    if e.scanned then return false, "this loss was already looked at" end
    e.scanned = true
    e.hostn, e.ours, e.from, e.omin = tonumber(p.hostn), tonumber(p.ours), s(p.mfrom), tonumber(p.mmin)
    e.order = (s(p.mtext) ~= "") and A.LossOrderQuote(p.mtext) or nil
    e.relay = A.LossOrderRelayed(p.mtext, e.id, e.ship) or nil   -- 574: read from the full text, before the quote is cut
    if A.MiaSave then pcall(A.MiaSave) end
    local giver
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if type(o) == "table" and s(o.id) ~= "" and s(o.id) == e.from then giver = o end
    end
    local hours, earlier = tonumber(A.LOSSARC.warnHours) or 0, false
    if hours > 0 then earlier = A.LossEarlier(L, e, hours) end
    local h, why = A.LossInquiryPacket(e, giver, earlier)
    if not h then log("no hearing on the loss of the " .. s(e.ship) .. ": " .. s(why)); return false, why end
    if not A.BoardConvene then return false, "no board" end
    A.BoardConvene(h, function(ok, err)
        log("INQUIRY on the order that lost the " .. s(e.ship) .. ": " .. s(h.who) .. (ok and " will be heard" or (" - not convened: " .. s(err))))
    end)
    return true
end
if RegisterEvent then
    RegisterEvent("AIChat.corps_eva_scan", function(_, param)
        local ok, err = pcall(A.LossAfterScan, param)
        if not ok then log("after-loss scan failed: " .. s(err)) end
    end)
end
-- live: the board has found on an order that lost a ship (aic_board.lua calls this once the finding is saved)
function A.LossBoardFinding(h, st, f)
    if type(h) ~= "table" or s(h.kind) ~= A.LOSS_ORDER_KIND or type(f) ~= "table" then return false end
    local lid = s(h.id):match("^order:(.-):[^:]*$")
    local e
    for _, x in ipairs((type(A._mia) == "table" and type(A._mia.losses) == "table") and A._mia.losses or {}) do
        if type(x) == "table" and s(x.id) == s(lid) then e = x end
    end
    local mates = A.LossMates(A._corps, tokOf(h.seed), (e and s(e.seed) ~= "") and tokOf(e.seed) or "")
    local fact = A.LossMatesFact(e, h, f)
    for _, m in ipairs(mates) do
        if A.WithCard and A.AddCardFact then pcall(A.WithCard, m.token, function(c) A.AddCardFact(c, fact, "game_observed", 9, "report") end) end
        if A.ConfEvent then pcall(A.ConfEvent, m.token, "answered", "board:" .. s(h.id)) end
    end
    -- the officer who lost the ship, if alive (adrift or brought home on the register), knows what the board made of the order
    local survivor = false
    for _, m in ipairs((e and s(e.seed) ~= "" and type(A._mia) == "table" and type(A._mia.list) == "table") and A._mia.list or {}) do
        if type(m) == "table" and s(m.seed) == s(e.seed) and (m.state == "adrift" or m.state == "recovered") then survivor = true end
    end
    if survivor and A.WithCard and A.AddCardFact then
        local mine = A.LossSurvivorFact(e, h, f)
        pcall(A.WithCard, tokOf(e.seed), function(c) A.AddCardFact(c, mine, "game_observed", 11, "report") end)
    end
    log("FINDING on the order that lost " .. ((e and ("the " .. s(e.ship))) or "a ship") .. ": " .. s(f.finding) .. " - "
        .. #mates .. " officer(s) under " .. s(h.who) .. " know of it" .. (survivor and ", and so does the officer who lost the ship" or ""))
    return true, #mates, survivor
end

-- ================================================================ BEAT 1b, THE RESCUE ANSWERS (586)
-- The search that finds our people adrift says "picking them up now" - a promise (aic_search.lua). What became of it used to
-- arrive as one notice per person (live 582: seven FALLEN notices), and nothing said the ship had stopped picking up. Now the
-- captain who went reports ONCE: who is aboard, who was not reached; and once more if he stops with people still out there.
-- Governed by "A loss with a survivor is told by" (A.LOSSARC.call): SEPARATE NOTICES keeps one notice per person.
A.LOSSARC_K.rescueGrace = 120   -- seconds after the pick-up is ordered before "stopped" may be said
-- vanilla order.rescue.inrange.xml: the sweep itself, the pick-up of one suit, and the approach it flies between them
local RESCUING = { RescueInRange = true, RescueShip = true, MoveToObject = true }
local function listAnd(t)
    if #t <= 1 then return s(t[1]) end
    return table.concat(t, ", ", 1, #t - 1) .. " and " .. s(t[#t])
end
local function withShip(ship)
    return (s(ship) == "" or s(ship) == "ship" or s(ship) == "a lost ship" or s(ship) == "a ship of ours") and "a ship of ours" or ("the " .. s(ship))
end
-- live: a search has ordered the pick-up (MD rescue=1): every person it found adrift is marked with the ship that went
function A.LossRescueSent(p)
    if type(p) ~= "table" or type(A._mia) ~= "table" or s(p.id) == "" then return 0 end
    local n = 0
    for _, su in ipairs(A.SearchSuits and A.SearchSuits(p.suits) or {}) do
        for _, m in ipairs(A._mia.list or {}) do
            if type(m) == "table" and m.state == "adrift" and s(m.seed) == s(su.seed) then
                m.resc = { id = s(p.id), ship = s(p.ship), officer = s(p.officer), t = (A.GameSeconds and A.GameSeconds()) or 0 }
                n = n + 1
            end
        end
    end
    if n > 0 and A.MiaSave then A.MiaSave() end
    log("RESCUE SENT " .. s(p.ship) .. " " .. s(p.id) .. " for " .. n .. " adrift in " .. s(p.sector))
    return n
end
-- pure: one report of what became of people adrift -> title, body | nil
-- got = { { name, where, id, sec } } aboard a ship of ours; gone = { { name } } not reached; ctx = { ship (lost with), sector }
function A.LossRescueText(got, gone, ctx)
    got, gone, ctx = got or {}, gone or {}, ctx or {}
    if #got + #gone == 0 then return nil end
    local function names(l) local t = {}; for _, x in ipairs(l) do t[#t + 1] = s(x.name) end; return listAnd(t) end
    local parts = {}
    local by, order = {}, {}
    for _, x in ipairs(got) do   -- by the ship that holds them
        local k = s(x.where) .. ((s(x.id) ~= "") and (" " .. s(x.id)) or "")
        if not by[k] then by[k] = { sec = s(x.sec) }; order[#order + 1] = k end
        by[k][#by[k] + 1] = x
    end
    for _, k in ipairs(order) do
        local g = by[k]
        parts[#parts + 1] = names(g) .. ((#g == 1) and " is" or " are") .. " safe aboard the " .. k .. ((g.sec ~= "") and (" in " .. g.sec) or "")
    end
    if #gone > 0 then
        parts[#parts + 1] = names(gone) .. ((#gone == 1) and " was not reached - the suit is gone" or " were not reached - the suits are gone")
    end
    local title = (#gone == 0) and ("RESCUED - " .. #got .. " of ours aboard")
        or ((#got == 0) and ("RESCUE FAILED - " .. #gone .. " of ours lost") or ("RESCUE - " .. #got .. " aboard, " .. #gone .. " lost"))
    return title, "Adrift after " .. withShip(ctx.ship) .. " was lost" .. ((s(ctx.sector) ~= "") and (" in " .. s(ctx.sector)) or "") .. ": "
        .. table.concat(parts, "; ") .. "."
end
local function captainOf(id)
    if s(id) == "" then return nil end
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if type(o) == "table" and s(o.id) == s(id) and s(o.name) ~= "" then return o end
    end
    return nil
end
-- live: say it once - the captain in his own words, else your second-in-command, else the plain record
local function tell(o, title, body, brief)
    local label, cmd, how = "Fleet Personnel", "", "plain"
    if o then
        local rank = (A.StoryRankTitle and o.token and A.StoryRankTitle(o.token)) or ""
        if A.RankSenderTitle and o.token then rank = A.RankSenderTitle(o.token, rank) end   -- 591 signed by the one rule
        label, cmd = ((rank ~= "") and (rank .. " ") or "") .. s(o.name), s(o.id)
        if A.VoiceFrom then
            local okV, r = pcall(A.VoiceFrom, { token = o.token, name = s(o.name), role = "the captain sent to bring the commander's people in", officer = true },
                title, body, "high", cmd, brief, label, "personnel")
            if okV and r == true then how = "in his own words" end
        end
    end
    if how == "plain" and A.VoicePersonnel then
        local okP, r = pcall(A.VoicePersonnel, title, body, "high", cmd, A.VoicePersonnelBrief and A.VoicePersonnelBrief(title) or nil)
        if okP and r then how = "by the second-in-command" end
    end
    if how == "plain" and AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = label, priority = "high", cmdid = cmd })
    end
    return label, how
end
-- live: the census has just settled these people (aic_mia.lua) -> the set of register records this one report told | nil
-- settled = { { m = register record, st = "recovered"|"fallen", f = the engine's answer } }
-- 778 (Codex's 774 replay, RELIEF-3): one census can settle people from two different losses, and the ship that picked someone
-- up need not be the ship that was sent. So: one report PER LOSS (the ship they were lost with + its sector), and the captain who
-- was sent speaks only when his own ship holds one of them or nobody was reached - never for a pick-up another ship made.
local SENT_BRIEF = "You went to pick up people of the commander's who were adrift in space suits, and you are reporting what became of them:"
    .. " who is aboard and who was not reached. Say it plainly. Do not soften a loss and do not claim more than the record."
local HELD_BRIEF = "People of the commander's who were adrift in space suits after a loss have been accounted for, and some are aboard your"
    .. " ship. Report what became of them as the record says: who is aboard which ship and who was not reached. Say it plainly. Do not"
    .. " soften a loss, do not claim more than the record, and do not say you were sent for them unless the record says so."
function A.LossRescueOutcome(settled)
    if tonumber(A.LOSSARC.call) == 0 or type(settled) ~= "table" then return nil end
    local groups, order = {}, {}
    for _, x in ipairs(settled) do
        local m = type(x) == "table" and x.m or nil
        if type(m) == "table" then
            local k = s(m.ship) .. "|" .. s(m.sector)
            local g = groups[k]
            if not g then g = { got = {}, gone = {}, marked = nil, m = m }; groups[k] = g; order[#order + 1] = k end
            g.marked = g.marked or m.resc
            if x.st == "recovered" then
                g.got[#g.got + 1] = { name = m.name, where = x.f and x.f.where, id = x.f and x.f.id, sec = x.f and x.f.sec, m = m }
            elseif x.st == "fallen" and m.reach ~= false then   -- #838: one the commander never heard was adrift stays unknown
                g.gone[#g.gone + 1] = { name = m.name, m = m }
            end
        end
    end
    local told, n = {}, 0
    for _, k in ipairs(order) do
        local g = groups[k]
        local got, gone, marked = g.got, g.gone, g.marked
        -- one person and no pick-up under way: the single notice says it
        if (#got + #gone) > 0 and (marked or (#got + #gone) >= 2) then
            local title, body = A.LossRescueText(got, gone, { ship = g.m.ship, sector = g.m.sector })
            if title then
                local sent = (type(marked) == "table") and s(marked.id) or ""
                local o, brief = nil, SENT_BRIEF
                local sentHolds = false
                for _, x in ipairs(got) do if sent ~= "" and s(x.id) == sent then sentHolds = true end end
                if sentHolds or (#got == 0 and sent ~= "") then
                    o = captainOf(sent)                      -- the captain who went, and whose ship has them (or reached no one)
                elseif got[1] then
                    o, brief = captainOf(got[1].id), HELD_BRIEF   -- another ship picked them up: its captain, never the one sent
                end
                local label, how = tell(o, title, body, brief)
                for _, x in ipairs(got) do told[x.m] = true end
                for _, x in ipairs(gone) do told[x.m] = true end
                n = n + 1
                A._lossRescueLast = { title = title, body = body, brief = brief, id = o and s(o.id) or "" }
                log("RESCUE OUTCOME " .. title .. " :: " .. body:sub(1, 260) .. " (" .. label .. ", " .. how .. ")")
            end
        end
    end
    if n == 0 then return nil end
    return told
end
-- pure: has the ship sent for this person stopped picking up? -> "stopped" | "fighting", its order, its sector | "lost" | nil
-- census = rows { id, order, sector }; losses = the loss log { id, ... }. Each is told once: a ship that breaks off to fight
-- (resc.fight) may take the pick-up up again, so a true stop afterwards (resc.off) is still told (587)
function A.LossRescueState(m, census, nowS, losses)
    local r = type(m) == "table" and m.resc or nil
    if type(r) ~= "table" or r.off or m.state ~= "adrift" then return nil end
    if (tonumber(nowS) or 0) - (tonumber(r.t) or 0) < A.LOSSARC_K.rescueGrace then return nil end
    for _, o in ipairs(type(census) == "table" and census or {}) do
        if type(o) == "table" and s(o.id) == s(r.id) then
            if RESCUING[s(o.order)] then return nil end
            if s(o.order):find("Attack", 1, true) then
                if r.fight then return nil end
                return "fighting", s(o.order), s(o.sector)
            end
            return "stopped", s(o.order), s(o.sector)
        end
    end
    -- not on the census: only the loss log may say the ship is gone (an empty census after a reload proves nothing)
    for _, l in ipairs(type(losses) == "table" and losses or {}) do
        if type(l) == "table" and s(l.id) == s(r.id) then return "lost" end
    end
    return nil
end
-- pure: g = { st, ord, r = the mark, sector, [1..n] = register records } -> title, body
function A.LossRescueOffText(g)
    local t = {}
    for _, m in ipairs(g) do t[#t + 1] = s(m.name) end
    local ship = s(g.r and g.r.ship) .. ((s(g.r and g.r.id) ~= "") and (" " .. s(g.r.id)) or "")
    local still = "Still adrift in space suits" .. ((s(g.sector) ~= "") and (" in " .. s(g.sector)) or "") .. ": " .. listAnd(t) .. "."
    if g.st == "lost" then
        return "RESCUE SHIP LOST - " .. #t .. " still adrift", "The " .. ship .. ", sent to bring our people in, has been lost. " .. still
            .. " Another ship with a dock can still reach them."
    end
    if g.st == "fighting" then
        return "RESCUE INTERRUPTED - " .. #t .. " still adrift", "The " .. ship .. " has broken off the pick-up to fight. " .. still
            .. " Send another ship with a dock if they cannot wait."
    end
    local ord = s(g.ord)
    local doing = ((ord == "" or ord == "Wait") and "is holding with no order") or ("is on another order (" .. ord .. ")")
    return "RESCUE STOPPED - " .. #t .. " still adrift", "The " .. ship .. " has stopped picking up survivors and " .. doing .. ". " .. still
        .. " Order the pick-up again, or send another ship with a dock, before the suits are lost."
end
-- live: after the census settled who it could (aic_mia.lua): people still adrift whose ship has stopped - told once per ship
function A.LossRescueWatch()
    if tonumber(A.LOSSARC.call) == 0 or type(A._mia) ~= "table" then return 0 end
    local census, nowS = A._corpsOfficersAll or A._corpsOfficers or {}, (A.GameSeconds and A.GameSeconds()) or 0
    local groups, order = {}, {}
    for _, m in ipairs(A._mia.list or {}) do
        local st, ord = A.LossRescueState(m, census, nowS, A._mia.losses)
        if st then
            local k = s(m.resc.id) .. "|" .. st
            if not groups[k] then groups[k] = { st = st, ord = ord, r = m.resc, sector = m.sector }; order[#order + 1] = k end
            table.insert(groups[k], m)
            if st == "fighting" then m.resc.fight = true else m.resc.off = true end
        end
    end
    for _, k in ipairs(order) do
        local g = groups[k]
        local title, body = A.LossRescueOffText(g)
        local label, how = tell((g.st ~= "lost") and captainOf(g.r.id) or nil, title, body,
            "You were picking up people of the commander's adrift in space suits, and you have stopped before all of them were aboard."
            .. " Report it plainly: that you stopped, what your ship is doing as the record says, and who is still out there.")
        log("RESCUE " .. g.st:upper() .. " " .. title .. " :: " .. body:sub(1, 260) .. " (" .. label .. ", " .. how .. ")")
    end
    if #order > 0 and A.MiaSave then A.MiaSave() end
    return #order
end
-- DEBUG RUN NOW (behind Test commands): the last rescue report, told again - the real record, a forced schedule
function A.LossRescueAgain()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    local l = A._lossRescueLast
    if type(l) ~= "table" then return false, "no rescue has reported in this session" end
    local label, how = tell(captainOf(l.id), l.title, l.body, l.brief)
    log("RESCUE OUTCOME (again) " .. s(l.title) .. " (" .. label .. ", " .. how .. ")")
    return true, "the last rescue report is told again by " .. label
end

log("aic_lossarc.lua loaded (officers remember losses for " .. s(A.LOSSARC.warnHours) .. " h)")
