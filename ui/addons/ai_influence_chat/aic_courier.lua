-- aic_courier.lua - COURIERS (#821/#823, GH #53 slice 2, SPEC-739 / SPEC-751 P1).
--
-- With comms range on (#820) a distant NPC cannot be spoken to. A courier is ORDERED (#823, Ken: "you open a comms channel
-- with a person and tell them what to do ... a direct order to a person to deliver a message"): "take this message to Xiaowen",
-- "tell your captain ...", "deliver this to the governor". The pilot's own model reads whom he means (verb "message", "to",
-- "text"); CourierRecipient below turns that into something the engine can find; MD (aic_opord_execution.xml, verb 'message')
-- sends his ship to where the recipient was LAST KNOWN to be, and it looks for him there (Courier_watch). The message is
-- delivered only when the engine says the ship is there. The recipient answers through the SAME conversation path a live
-- chat uses (SendDirectChat: his card, his memory, the dice, orders with receipts), once. The answer is in your hands only
-- when the courier is back in your sector. A courier lost on the way loses the message, and nothing is ever invented for it.
-- The courier knows what he carries (#714 ledger): a turned courier can leak it.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][COURIER] " .. tostring(m)) end end

A.COURIER = { MSG_MAX = 600, REPLY_MAX = 1500,
    -- "your captain", "your superior", "the officer above you": the engine's chain (the ship's commander) decides who
    SUPERIOR = { "superior", "your captain", "my captain", "the captain", "your commander", "commanding officer", "above you",
                 "your boss", "your admiral", "the admiral", "fleet commander", "your officer", "the officer above",
                 -- #823f the model writes the bare word (live grid: "target":"captain")
                 " captain ", " my commander ", " admiral " } }
-- 629 SETTINGS MILITARY > ORDERS "A matter you send to someone": 1 IS CARRIED* (the errand line of 621 rides on your words) /
-- 0 AS THEY JUDGE (no line: the captain decides alone what your words call for; a promise with no order is still told to you)
if A.COURIER.errand == nil then A.COURIER.errand = 1 end

-- pure: a message order as the model wrote it -> the step, its recipient in `to`, never a place to fly to (the place resolvers
-- would read a person's name as a station and refuse the step)
function A.CourierStepPrep(step)
    local o = {}
    for k, v in pairs(step) do o[k] = v end
    if not o.to or tostring(o.to) == "" then o.to = o.recipient or o.target or o.who end
    if o.who and o.who == o.to then o.who = nil end
    o.target, o.sector = nil, nil
    return o
end

local RANK_PREFIX_WORDS = {
    admiral = true, rear = true, captain = true, commander = true, commodore = true,
    general = true, lieutenant = true, ensign = true, chief = true, officer = true, acting = true, fleet = true,
}
local function splitRankAndPerson(raw)
    local s = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    if s == "" then return "", "" end
    local words, titleWords = {}, {}
    for w in s:gmatch("%S+") do words[#words + 1] = w end
    local idx = 1
    while idx < #words and RANK_PREFIX_WORDS[words[idx]:lower()] do
        titleWords[#titleWords + 1] = words[idx]
        idx = idx + 1
    end
    local person = table.concat(words, " ", idx)
    local title = table.concat(titleWords, " ")
    return person ~= "" and person or s, title
end

-- pure: whom a message is for, from the commander's words -> { k = superior | governor | ship | station, id, name } or nil, why.
-- own = OwnShipList() rows { id, name, pilot }; stations = AllStations(ctx) rows; people = the #790 roster { name, post }.
function A.CourierRecipientPure(to, own, stations, people, pick, resolvePlace)
    local t = tostring(to or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local low = " " .. t:lower() .. " "
    if t == "" then return nil, "whom should the message go to?" end
    -- #823j "the manager of the HAT Argon Trading Station in Hatikvah's Choice I" (live: unresolved): the post's holder at that place
    -- #833 the article is optional (live: the model wrote "captain of the Okinawa", and " captain " made it the courier's superior)
    local bare = t:gsub("^[Tt]he%s+", "")
    local role, place = bare:match("^(%a+)%s+of%s+(.+)$")
    if not role then role, place = bare:match("^(%a+)%s+aboard%s+(.+)$") end
    if role and place and ({ manager = 1, captain = 1, commander = 1, pilot = 1, skipper = 1, master = 1 })[role:lower()] then
        local r = A.CourierRecipientPure(place, own, stations, people, pick, resolvePlace)
        if r and (r.k == "station" or r.k == "ship") then r.person = nil return r end
        if r then return r end
        -- #823k a station beyond this sector: only the engine knows it - MD finds it BY EXACT NAME among the stations the
        -- commander knows (and in the sector, when one is given); ambiguous or unknown = refused there
        local nm, sec = place:match("^(.-)%s+in%s+([%u][%w' %-]+)$")
        nm = (nm or place):gsub("^[Tt]he%s+", "")
        return { k = "stationname", id = "", name = nm, sec = sec or "" }
    end
    -- "... in Hatikvah's Choice I": the sector narrows nothing the idcode does not - drop it and try again
    local core = t:match("^(.-)%s+in%s+[%u][%w' %-]+$")
    if core and core ~= "" and core ~= t then
        local r = A.CourierRecipientPure(core, own, stations, people, pick, resolvePlace)
        if r then return r end
    end
    -- #823b "Xiaowen Jackson aboard the Aegis": the person, else his ship or station (live: the whole phrase matched nothing)
    local who, where = t:match("^(.-)%s+aboard%s+(.+)$")
    if not who then who, where = t:match("^(.-)%s+[oa][nt]%s+the%s+(.+)$") end
    if who and who ~= "" then
        local r = A.CourierRecipientPure(who, own, stations, people, pick, resolvePlace)
        if r then return r end
        return A.CourierRecipientPure(where, own, stations, people, pick, resolvePlace)
    end
    local byPilot = {}
    for _, r in ipairs(own or {}) do
        local seen = {}
        for _, n in ipairs(type(r.crew) == "table" and r.crew or { r.pilot }) do
            if n and n ~= "" and not seen[n] then seen[n] = true; byPilot[#byPilot + 1] = { id = r.id, name = n } end
        end
    end
    local rPerson, rTitle = splitRankAndPerson(t)
    local namedWithRank = rTitle ~= "" and rPerson ~= "" and not RANK_PREFIX_WORDS[rPerson:lower()] and rPerson:lower() ~= "superior"
    if namedWithRank and pick then
        local q = pick(byPilot, t) and t or (pick(byPilot, rPerson) and rPerson or nil)
        local pid = q and pick(byPilot, q) or nil
        if pid then
            local pwho = rPerson
            for _, e in ipairs(byPilot) do if e.id == pid and (" " .. e.name:lower() .. " "):find(" " .. q:lower(), 1, true) then pwho = e.name end end
            return { k = "ship", id = pid, name = pwho, person = pwho }
        end
    end
    if not namedWithRank then
        for _, w in ipairs(A.COURIER.SUPERIOR) do if low:find(w, 1, true) then return { k = "superior", name = t } end end
    end
    if low:find("governor", 1, true) then
        local can, _, ent = nil, nil, nil
        if resolvePlace then can, _, ent = resolvePlace((t:gsub("[Gg]overnor%s*o?f?%s*", "")), stations or {}) end
        return { k = "governor", id = ent and ent.id or nil, name = t }
    end
    -- a person of yours, by name (the pilots of your ships)
    local pid = pick and pick(byPilot, t)   -- OwnShipPick: the idcode of the ONE match, or nil
    if pid then
        local who = t
        for _, e in ipairs(byPilot) do if e.id == pid and (" " .. e.name:lower() .. " "):find(" " .. t:lower(), 1, true) then who = e.name end end
        return { k = "ship", id = pid, name = who, person = who }
    end
    -- one of your ships, by name ("the Helios")
    local sid = pick and pick(own or {}, t)
    if sid then return { k = "ship", id = sid, name = t } end
    -- a station, by name (its manager)
    if resolvePlace then
        local can, amb, ent = resolvePlace(t, stations or {})
        if ent and ent.id then return { k = "station", id = ent.id, name = can } end
        if amb then return nil, "\"" .. t .. "\" could mean " .. table.concat(amb, " or ") .. " - say which" end
    end
    -- someone the commander has dealt with (#790 roster): his post is where to look
    for _, q in ipairs(people or {}) do
        if q.name and q.post and (" " .. q.name:lower() .. " "):find(" " .. t:lower(), 1, true) then
            if resolvePlace then
                local can, _, ent = resolvePlace(q.post, stations or {})
                if ent and ent.id then return { k = "station", id = ent.id, name = q.name } end
            end
        end
    end
    return nil, "nobody called " .. t .. " is known - say who and where"
end
-- #823b THE FLOOR (Ken's examples, live: "Take this message to Xiaowen Jackson aboard the Aegis: report ..." became two goto_sector
-- steps and a captain who SAID he would deliver it). The player's own words decide when they plainly order a message carried:
-- pure -> { to, text } | nil
local CARRY = { "take this message to ", "take the message to ", "take a message to ", "take my message to ", "take this to ",
                "carry this message to ", "carry a message to ", "carry this to ", "deliver this message to ", "deliver the message to ",
                "deliver a message to ", "deliver this to ", "deliver my message to ", "bring this message to ", "send word to ",
                "get this message to ", "get word to ", "pass this message to ", "pass this on to ", "relay this to ",
                "relay this message to ", "give this message to " }
function A.CourierOrderText(text)
    local raw = tostring(text or "")
    local low = raw:lower()
    local to, rest
    for _, w in ipairs(CARRY) do
        local i = low:find(w, 1, true)
        if i then
            local tail = raw:sub(i + #w)
            to, rest = tail:match("^%s*(.-)%s*[:;%-,]%s*(.+)$")
            if not to then to, rest = tail:match("^%s*(.-)%s+that%s+(.+)$") end
            if not to then to, rest = tail:match("^%s*(.-)%s+and%s+tell%s+%a+%s+(.+)$") end
            if not to then to, rest = tail:gsub("[%.!]+$", ""), raw end
            break
        end
    end
    if not to then
        -- "go find X and tell him to come back here"
        local x, r = raw:match("[Gg]o%s+find%s+(.-)%s+and%s+tell%s+%a+%s+(.+)$")
        if x then to, rest = x, r end
    end
    if not to then
        -- "tell your captain / your superior / the governor / the closest officer above you ..." (a relation, never "tell me")
        local x = low:match("tell%s+(.+)$")
        if x then
            for _, w in ipairs(A.COURIER.SUPERIOR) do
                local j = x:find(w, 1, true)
                local pre = j and x:sub(1, j - 1) or ""
                local _, nw = pre:gsub("%a+", "")
                if j == 1 or (j and (pre:match("^the%s") or pre:match("^your%s")) and nw <= 4) then   -- "the closest officer above you"
                    local cut = j + #w - 1
                    to = raw:sub(#raw - #x + 1, #raw - #x + cut)
                    rest = raw:sub(#raw - #x + cut + 1):gsub("^%s*[:,]?%s*", ""):gsub("^that%s+", "")
                    break
                end
            end
            if not to and (x:match("^the governor") or x:match("^our governor") or x:match("^your governor")) then
                to = "governor"
                rest = raw:sub(#raw - #x + 1):gsub("^%a+%s+governor%s*[:,]?%s*", ""):gsub("^that%s+", "")
            end
        end
    end
    if not to or to == "" then return nil end
    to = to:gsub("^%s+", ""):gsub("[%s%.!,]+$", "")
    rest = tostring(rest or ""):gsub("^%s+", "")
    if rest == "" then rest = raw end
    return { to = to, text = rest }
end
-- #829b pure: EVERY letter in the commander's line ("Take a message to X: ... Then take a message to Y: ...") -> { {to, text}, ... }
function A.CourierOrderTexts(text)
    local raw, low, out, pos = tostring(text or ""), tostring(text or ""):lower(), {}, 1
    local starts = {}
    for _, w in ipairs(CARRY) do
        local i = 1
        while true do
            local a = low:find(w, i, true)
            if not a then break end
            starts[#starts + 1] = a
            i = a + #w
        end
    end
    table.sort(starts)
    if #starts <= 1 then
        local one = A.CourierOrderText(raw)
        return one and { one } or {}
    end
    for k, a in ipairs(starts) do
        local b = starts[k + 1] and (starts[k + 1] - 1) or #raw
        local seg = raw:sub(a, b):gsub("%s*[Tt]hen%s*$", ""):gsub("%s*[Aa]nd%s*$", "")
        local m = A.CourierOrderText(seg)
        if m then out[#out + 1] = m end
    end
    return out
end
-- live: the model's orders, completed from the player's words -> new list, steps dropped | nil
local MOVEWORD = { goto_sector = true, move_to = true, dock = true }   -- #823j dock too: the errand moves itself (live: a dock step rode along)
function A.CourierFloor(text, olist)
    -- #823e a message moves its own courier: the model's flights beside it are its plan for the errand, not orders (live: it flew
    -- to Hewa's Twin and back while the message itself was refused)
    local hasMsg, have = false, {}
    for _, o in ipairs(olist or {}) do
        if type(o) == "table" and tostring(o.verb):lower() == "message" then
            hasMsg = true
            have[#have + 1] = tostring(o.to or o.target or o.recipient or ""):lower()
        end
    end
    if hasMsg then
        local out, dropped, added = {}, 0, 0
        for _, o in ipairs(olist) do
            if type(o) == "table" and MOVEWORD[tostring(o.verb):lower()] then dropped = dropped + 1 else out[#out + 1] = o end
        end
        -- #829b live: two letters asked, one message step written - the letters the model left out are added, in order. Only when
        -- the line holds MORE letters than he wrote (he may re-address one: "Bob" -> GAP-189 is the same letter, never a second)
        local letters = A.CourierOrderTexts(text)
        local room = #letters - #have
        for _, m in ipairs(room > 0 and letters or {}) do
            local mt, seen = m.to:lower():gsub("%f[%a]the%s+", ""), false
            for _, h in ipairs(have) do
                local hh = h:gsub("%f[%a]the%s+", "")
                if hh ~= "" and (hh:find(mt, 1, true) or mt:find(hh, 1, true)) then seen = true end
            end
            if not seen and added < room then out[#out + 1] = { verb = "message", to = m.to, text = m.text }; added = added + 1 end
        end
        if dropped == 0 and added == 0 then return nil end
        return out, dropped, { to = "(the model's own message step" .. (added > 0 and (" + " .. added .. " letter(s) it left out") or "") .. ")" }
    end
    local ms = A.CourierOrderTexts(text)
    if #ms == 0 then return nil end
    local m = ms[1]
    local out, dropped = {}, 0
    for _, x in ipairs(ms) do out[#out + 1] = { verb = "message", to = x.to, text = x.text } end
    for _, o in ipairs(olist or {}) do
        if type(o) == "table" and MOVEWORD[tostring(o.verb):lower()] then dropped = dropped + 1 else out[#out + 1] = o end
    end
    return out, dropped, m
end
-- pure (622, live 621: "Aquila answers to no officer" - the seat was looked up by ctx.target, which is the officer's NAME in a
-- live conversation): the speaker's seat in the corps registry, by his record token ("npc" + his seed, as aic_uix.lua builds
-- it); a context that carries a token as its target (the gates' short form) still resolves. -> billet id | nil
function A.CourierSeatOf(st, ctx)
    if type(st) ~= "table" or type(st.by) ~= "table" or type(ctx) ~= "table" then return nil end
    local sd = tostring(ctx.seed or ctx.npc_seed or "")
    if sd ~= "" and sd ~= "nil" then
        local bid = st.by["npc" .. (sd:gsub("%-", "m"))]
        if bid then return bid end
    end
    return st.by[tostring(ctx.target or "")]
end

-- ---------------------------------------------------------------- 621 A MATTER SENT TO SOMEONE IS AN ERRAND
-- (Ken live 2026-11-13: "Refer this to the Admiral ... contact me back" -> she promised to forward it and sent nothing; the floor
-- model, replayed from the raw dump: 0 of 3 message orders as sent, 3 of 3 with this line on the Commander's words.)
-- the words that send a matter to a person. Ask-forms name a superior on purpose: "ask the officer of the Nova to hold" is an
-- order handed down, not a message.
local ERRAND = { "refer this", "refer it", "refer the", "refer my", "relay ", "forward this", "forward it", "forward my", "pass this on",
    "pass it on", "pass the word", "pass my", "take it to ", "take this to ", "raise it with ", "raise this with ", "up the chain",
    "consult ", "check with ", "talk to ", "speak to ", "speak with ", "ask the admiral", "ask admiral", "ask your superior",
    "ask your captain", "ask your commander", "tell the admiral", "tell admiral", "tell your superior" }
local NOT_A_PERSON = { you = true, me = true, us = true, yourself = true, myself = true, each = true }
-- pure: the phrase in the Commander's line that sends a matter to someone, or nil ("I want to talk to you" is not one)
function A.CourierErrandWords(text)
    local low = " " .. tostring(text or ""):lower():gsub("%s+", " ") .. " "
    for _, w in ipairs(ERRAND) do
        local from = 1
        while true do
            local i, j = low:find(w, from, true)
            if not i then break end
            local nxt = low:sub(j + 1):match("^%s*(%a+)")
            if not (w:sub(-1) == " " and NOT_A_PERSON[nxt or ""]) then return (w:gsub("%s+$", "")) end
            from = j + 1
        end
    end
    return nil
end
-- pure: the line that rides on the Commander's words -> string | nil. sup = { person, title } the officer above her by the corps
function A.CourierErrandLinePure(text, sup)
    if not A.CourierErrandWords(text) then return nil end
    local low = tostring(text or ""):lower()
    local who = type(sup) == "table" and tostring(sup.person or "") or ""
    local named = who ~= "" and (low:find("admiral", 1, true) or low:find("superior", 1, true) or low:find("up the chain", 1, true)
        or low:find("above you", 1, true) or low:find(who:lower(), 1, true)) and true or false
    local to = named and ('"to": "superior" (the officer above you: ' .. ((tostring(sup.title or "") ~= "") and (tostring(sup.title) .. " ") or "") .. who .. ")")
        or '"to": whoever it is for (a name, a ship, a station, or "superior" for the officer above you)'
    return ' [AN ERRAND: the Commander is sending this matter to someone else. It is done by an order, never by words: verb "message", '
        .. to .. ', "text": the matter in the Commander\'s own words. You carry it, the answer comes back with you, and you report it'
        .. " to the Commander then. Saying you will forward it sends nothing.]"
end
-- live: only for one of the Commander's own captains (the people who can carry a message)
function A.CourierErrandLine(text, ctx)
    if type(ctx) ~= "table" or tostring(ctx.npc_owned or "") ~= "1" or tostring(ctx.role or "") ~= "captain" then return nil end
    -- 624 (live 623: the line rode on a DELIVERED message and the Admiral tried to forward it): a message being handed over is
    -- read and answered - it is not the Commander giving this officer an errand
    if ctx.courier then return nil end
    if tonumber(A.COURIER.errand) == 0 then return nil end   -- 629 the setting: AS THEY JUDGE
    local consult, _, message, _, superior = A.CourierConsultIntent(text, ctx, A._lastCard)
    if consult and message then
        return ' [Officer consultation: if you agree to ask, include one orders step with verb "message", to "'
            .. message.to .. '"' .. (superior and (" (the officer above you: " .. superior .. ")") or "")
            .. ' and the question in text. It requests advice only. You can report an answer once it returns.]'
    end
    local sup
    local st = A._corps
    if type(st) == "table" and type(st.by) == "table" and A.CorpsSuperiorOf and A.CorpsLayout then
        local bid = A.CourierSeatOf(st, ctx)
        if bid then
            local ok, occ, at = pcall(A.CorpsSuperiorOf, st, bid)
            if ok and type(occ) == "table" and tostring(occ.n or "") ~= "" then
                local b = at and A.CorpsLayout().byId[at]
                sup = { person = tostring(occ.n), title = (b and A.CorpsTitle and A.CorpsTitle(b.rank)) or "" }
            end
        end
    end
    return A.CourierErrandLinePure(text, sup)
end

-- pure (619): the officer above the one speaking, by the CORPS registry -> { k = "ship", id = his ship's code, name, person } | nil.
-- st = the corps state (by[token] = seat, seat[...] = occupant); officers = the census rows ({ token, id = ship code }).
function A.CourierCorpsSuperior(st, ctx, officers)
    if type(st) ~= "table" or type(st.by) ~= "table" or type(ctx) ~= "table" or not A.CorpsSuperiorOf then return nil end
    local bid = A.CourierSeatOf(st, ctx)
    if not bid then return nil end
    local ok, occ = pcall(A.CorpsSuperiorOf, st, bid)
    if not ok or type(occ) ~= "table" or tostring(occ.t or "") == "" then return nil end
    for _, o in ipairs(type(officers) == "table" and officers or {}) do
        if tostring(o.token or "") == tostring(occ.t) and tostring(o.id or "") ~= "" then
            return { k = "ship", id = tostring(o.id), name = tostring(occ.n or o.name or ""), person = tostring(occ.n or o.name or ""), corps = true }
        end
    end
    return nil
end

local function chainOwnRows(ctx)
    local rows, byId = {}, {}
    local speaker = type(ctx) == "table" and tostring(ctx.target or ""):lower():gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    local selfShip = type(ctx) == "table" and tostring(ctx.npc_shipid or ""):upper() or ""
    local function addRow(id, shipName, rawPilot, isSup)
        local uid = tostring(id or ""):upper():match("^%s*(.-)%s*$")
        if uid == "" or uid == selfShip then return end
        local person, title = splitRankAndPerson(rawPilot)
        if person ~= "" and speaker ~= "" and person:lower() == speaker then return end
        local r = byId[uid]
        if not r then
            r = { id = uid, name = tostring(shipName or uid), pilot = person ~= "" and person or nil, crew = {}, title = title, superior = isSup == true }
            if person ~= "" then r.crew[1] = person end
            byId[uid] = r
            rows[#rows + 1] = r
        else
            if isSup then r.superior = true end
            if title ~= "" and (not r.title or r.title == "") then r.title = title end
            if person ~= "" then
                if not r.pilot or r.pilot == "" then r.pilot = person end
                local seen = false
                for _, c in ipairs(r.crew) do if c == person then seen = true; break end end
                if not seen then r.crew[#r.crew + 1] = person end
            end
        end
    end
    for _, r in ipairs(A.OwnShipList and A.OwnShipList() or {}) do
        if type(r) == "table" and r.id then
            addRow(r.id, r.name, r.pilot, false)
            if type(r.crew) == "table" and byId[tostring(r.id):upper()] then
                local dst = byId[tostring(r.id):upper()]
                for _, c in ipairs(r.crew) do
                    local seen = false
                    for _, ec in ipairs(dst.crew) do if ec == c then seen = true; break end end
                    if not seen and c ~= "" then dst.crew[#dst.crew + 1] = c end
                end
            end
        end
    end
    local sup = A.CourierCorpsSuperior and A.CourierCorpsSuperior(A._corps, ctx, A._corpsOfficersAll or A._corpsOfficers)
    if type(sup) == "table" and tostring(sup.id or "") ~= "" then
        addRow(sup.id, sup.name, sup.person or sup.name, true)
    end
    if type(ctx) == "table" and tostring(ctx.supship or "") ~= "" then
        addRow(ctx.supship, ctx.supship, ctx.supname, true)
    end
    for _, o in ipairs(A._corpsOfficersAll or A._corpsOfficers or {}) do
        if type(o) == "table" and tostring(o.id or "") ~= "" then
            addRow(o.id, o.ship or o.id, o.name, false)
        end
    end
    if type(ctx) == "table" and type(ctx.fleet) == "string" and ctx.fleet ~= "" then
        for seg in ctx.fleet:gmatch("[^;]+") do
            local sid, sname, paren = seg:match("^%s*(%u%u%u%-%d%d%d)%s+([^%(]-)%s*(%b())")
            if sid and paren then
                local who = paren:sub(2, -2):match("^%s*([^,]+)")
                if who and who ~= "" then addRow(sid, sname:gsub("%s+$", ""), who, false) end
            end
        end
    end
    return rows
end

function A.CourierRecipient(to, ctx)
    local own = chainOwnRows(ctx)
    local r, why = A.CourierRecipientPure(to, own, A.AllStations and A.AllStations(ctx) or {},
        (A._people and A._people.list) or {}, A.OwnShipPick, A.ResolvePlace)
    -- CLAUDE (Codex paused) 619 (Ken live 2026-11-13: "refer it to the Admiral, then contact me back" -> "Aquila answers to no
    -- officer: the commander is his superior"): the officer above this one is the CORPS's - authority is the registry, not the
    -- ship's commander in the engine's fleet tree. With no corps superior (the top of the chain) the old answer stands.
    if type(r) == "table" and r.k == "superior" then
        local sup = A.CourierCorpsSuperior(A._corps, ctx, A._corpsOfficersAll or A._corpsOfficers)
        if sup then
            log("the officer above " .. tostring(ctx and ctx.target) .. " by the corps registry: " .. sup.name .. " (" .. sup.id .. ")")
            return sup
        end
        if type(ctx) == "table" and tostring(ctx.supship or "") ~= "" then
            local person = splitRankAndPerson(ctx.supname)
            return { k = "ship", id = tostring(ctx.supship):upper(), name = person ~= "" and person or tostring(ctx.supship),
                person = person ~= "" and person or nil, corps = true }
        end
    end
    return r, why
end

local CONSULT_REASK_PHRASES = {
    "that was earlier", "that was before", "since earlier", "since then",
    "once more", "one more time", "another check", "fresh answer", "fresh advice",
    "updated advice", "new advice", "has changed", "have changed", "might have changed",
    "may have changed", "still stands",
}
function A.CourierIsReask(text)
    if A.CloudIsReask then return A.CloudIsReask(text) end
    local l = tostring(text or ""):lower():gsub("%s+", " ")
    if l == "" then return false end
    if l:find("%f[%a]again%f[%A]") or l:find("%f[%a]re%-?ask%f[%A]")
        or l:find("%f[%a]re%-?check%f[%A]") or l:find("%f[%a]re%-?confirm%f[%A]") then
        return true
    end
    for _, p in ipairs(CONSULT_REASK_PHRASES) do
        if l:find(p, 1, true) then return true end
    end
    return false
end

-- DEC-192: a consultation is a question in the Commander's latest words, not a model-chosen flag.
local CONSULTSTART = { "consult with ", "consult ", "check with ", "refer the question to ", "refer the matter to ",
    "refer this to ", "refer it to ", "ask " }
local CONSULTBACK = { "call me back", "contact me back", "get back to me", "report back", "let me know" }
local CONSULTQUERY = { " whether ", " if ", " what ", " how ", " when ", " where ", " why ", " which ", " in case " }
local function cleanConsultWho(who)
    local w = tostring(who or ""):gsub("[%s%.,!?]+$", "")
    while true do
        local n = w:gsub(",?%s+[Bb][Yy]%s+[Cc][Oo][Mm][Mm][Ss]$", "")
            :gsub(",?%s+[Oo][Vv][Ee][Rr]%s+[Tt][Hh][Ee]%s+[Cc][Oo][Mm][Mm][Ss]$", "")
            :gsub(",?%s+[Oo][Vv][Ee][Rr]%s+[Cc][Oo][Mm][Mm][Ss]$", "")
            :gsub(",?%s+[Oo][Nn]%s+[Tt][Hh][Ee]%s+[Cc][Oo][Mm][Mm][Ss]$", "")
            :gsub(",?%s+[Oo][Nn]%s+[Cc][Oo][Mm][Mm][Ss]$", "")
            :gsub(",?%s+[Vv][Ii][Aa]%s+[Cc][Oo][Mm][Mm][Ss]$", "")
            :gsub(",?%s+[Bb][Yy]%s+[Rr][Aa][Dd][Ii][Oo]$", "")
            :gsub(",?%s+[Oo][Vv][Ee][Rr]%s+[Tt][Hh][Ee]%s+[Rr][Aa][Dd][Ii][Oo]$", "")
            :gsub(",?%s+[Oo][Vv][Ee][Rr]%s+[Rr][Aa][Dd][Ii][Oo]$", "")
            :gsub(",?%s+[Oo][Nn]%s+[Tt][Hh][Ee]%s+[Rr][Aa][Dd][Ii][Oo]$", "")
            :gsub(",?%s+[Oo][Nn]%s+[Rr][Aa][Dd][Ii][Oo]$", "")
            :gsub(",?%s+[Vv][Ii][Aa]%s+[Rr][Aa][Dd][Ii][Oo]$", "")
            :gsub(",?%s+[Ff][Oo][Rr]%s+[Mm][Ee]$", "")
            :gsub(",?%s+[Ff][Oo][Rr]%s+[Uu][Ss]$", "")
            :gsub(",?%s+[Oo][Nn]%s+[Mm][Yy]%s+[Bb][Ee][Hh][Aa][Ll][Ff]$", "")
            :gsub(",?%s+[Oo][Nn]%s+[Oo][Uu][Rr]%s+[Bb][Ee][Hh][Aa][Ll][Ff]$", "")
            :gsub(",?%s+[Pp][Ll][Ee][Aa][Ss][Ee]$", "")
            :gsub(",?%s+[Rr][Ii][Gg][Hh][Tt]%s+[Nn][Oo][Ww]$", "")
            :gsub(",?%s+[Rr][Ii][Gg][Hh][Tt]%s+[Aa][Ww][Aa][Yy]$", "")
            :gsub(",?%s+[Ff][Ii][Rr][Ss][Tt]$", "")
            :gsub("%s+[Nn][Oo][Ww]$", "")
            :gsub("%s+[Aa][Gg][Aa][Ii][Nn]$", "")
            :gsub("%s+[Oo][Nn][Cc][Ee]%s+[Mm][Oo][Rr][Ee]$", "")
            :gsub("[%s%.,!?]+$", "")
        if n == w then break end
        w = n
    end
    return w
end
local ADDRESS_TITLES = {
    "lieutenant commander", "rear admiral",
    "lieutenant", "commander", "captain", "commodore", "admiral",
    "ensign", "general", "chief", "officer", "skipper", "pilot",
    "lcdr", "lt", "cdr", "capt", "cdre", "radm", "adm",
}
local function stripLeadingAddressRank(raw)
    local cur = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^acting%s+", "")
    local hadRank = raw:lower():match("^%s*acting%s+") ~= nil
    local candidates = {}
    for _, r in ipairs(ADDRESS_TITLES) do candidates[#candidates + 1] = r end
    for _, r in ipairs(A.RANK_TITLES or {}) do candidates[#candidates + 1] = r:lower() end
    table.sort(candidates, function(a, b) return #a > #b end)
    while cur ~= "" do
        local matched = false
        for _, rl in ipairs(candidates) do
            if cur == rl or cur == rl .. "." then
                return "", true
            elseif cur:sub(1, #rl + 1) == rl .. " " then
                cur = cur:sub(#rl + 2):gsub("^%s+", "")
                hadRank, matched = true, true
                break
            elseif cur:sub(1, #rl + 2) == rl .. ". " then
                cur = cur:sub(#rl + 3):gsub("^%s+", "")
                hadRank, matched = true, true
                break
            end
        end
        if not matched then break end
    end
    return cur, hadRank
end
local function consultAddress(text, speaker)
    local title, body = text:match("^([^,.:;!?]+)[,.:]%s*()")
    if not title then return end
    local rest, hadRank = stripLeadingAddressRank(title)
    if rest == "" then return hadRank and body or nil end
    if speaker == "" then return nil end
    if rest == speaker then return body end
    local spkParts = {}
    for w in speaker:gmatch("[%a%-']+") do
        if #w >= 2 and not RANK_PREFIX_WORDS[w] then spkParts[w] = true end
    end
    local nWords = 0
    for token in rest:gmatch("%S+") do
        local clean = token:gsub("^[^%a]+", ""):gsub("[^%a%-']+$", "")
        if clean == "" or not spkParts[clean] then return nil end
        nWords = nWords + 1
    end
    if nWords >= 1 and nWords <= 4 then return body end
end

local function consultSentenceTail(text, clause, ending)
    clause = clause .. ending .. "$"
    return text:find("[%.;?!]%s*" .. clause)
        or text:find("[%.;?!]%s*then%s+" .. clause)
        or text:find("[%.;?!]%s*and%s+" .. clause)
        or text:find("[%.;?!]%s*and%s+then%s+" .. clause)
end

local CALLBACK_ORDER_WORDS = {
    hold = true, patrol = true, attack = true, engage = true, dock = true, move = true,
    fly = true, go = true, buy = true, sell = true, mine = true, follow = true,
    escort = true, withdraw = true, retreat = true, deliver = true, take = true,
    carry = true, deploy = true, launch = true, rescue = true, ["return"] = true,
    explore = true, scout = true,
}
local CALLBACK_ANSWER_CUES = {
    "answer", "reply", "repli", "advic", "advis", "respon", "say", "said",
    "think", "recommend", "word", "input", "assess", "opinion", "take",
    "hear", "decision", "guidance", "thoughts",
}
local CALLBACK_LEADS = {
    "[%.;?!]%s*and%s+then%s+",
    "[%.;?!]%s*then%s+",
    "[%.;?!]%s*and%s+",
    "[%.;?!]%s*",
    "[,%.]?%s+and%s+then%s+",
    "[,%.]?%s+then%s+",
    "[,%.]?%s+and%s+",
}
local function validCallbackRemainder(rem)
    local r = tostring(rem or ""):gsub("^[%s]+", ""):gsub("[%.!?%s]+$", "")
    if r == "" then return true end
    if #r > 64 or r:find("[;,:]") or r:find("%f[%a]and%f[%A]")
        or r:find("%f[%a]then%f[%A]") or r:find("%f[%a]to%f[%A]") then
        return false
    end
    for w in r:gmatch("%a+") do
        if CALLBACK_ORDER_WORDS[w] and not (w == "take" and (r:find("her take", 1, true) or r:find("his take", 1, true) or r:find("their take", 1, true))) then
            return false
        end
    end
    if not (r:match("^with%s+") or r:match("^on%s+") or r:match("^what%s+") or r:match("^whatever%s+")
        or r:match("^her%s+") or r:match("^his%s+") or r:match("^their%s+")
        or r:match("^the%s+") or r:match("^your%s+")) then
        return false
    end
    for _, cue in ipairs(CALLBACK_ANSWER_CUES) do
        if r:find(cue, 1, true) then return true end
    end
    return false
end

local function consultCallbackTail(text)
    for _, back in ipairs(CONSULTBACK) do
        for _, lead in ipairs(CALLBACK_LEADS) do
            local from = 1
            while true do
                local s, e = text:find(lead .. back, from)
                if not s then break end
                if validCallbackRemainder(text:sub(e + 1)) then return s end
                from = s + 1
            end
        end
    end
end

local function consultWordsSingle(text, speaker)
    local raw = tostring(text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
    local low = raw:lower()
    while true do
        local body = consultAddress(low, speaker) or low:match("^please[%s,]+()")
            or low:match("^could you%s+()") or low:match("^would you%s+()") or low:match("^can you%s+()")
        if not body then break end
        raw, low = raw:sub(body), low:sub(body)
    end
    local callback = consultCallbackTail(low)
    if callback then
        local keepQ = (low:sub(callback, callback) == "?") and 0 or 1
        raw, low = raw:sub(1, callback - keepQ), low:sub(1, callback - keepQ)
    end
    -- A distinct imperative can follow the question. An embedded "hold position" stays advice.
    local hold = consultSentenceTail(low, "hold%s+position", "[%.!]*")
        or low:find(",%s+and%s+then%s+hold%s+position[.!]*$")
        or low:find(",%s+and%s+hold%s+position[.!]*$")
        or low:find(",%s+then%s+hold%s+position[.!]*$")
    if hold then
        raw, low = raw:sub(1, hold - 1), low:sub(1, hold - 1)
        local earlierCallback = not callback and consultCallbackTail(low)
        if earlierCallback then
            local keepEQ = (low:sub(earlierCallback, earlierCallback) == "?") and 0 or 1
            raw, low = raw:sub(1, earlierCallback - keepEQ), low:sub(1, earlierCallback - keepEQ)
        end
    end
    -- Other compound instructions stay on the established multi-step route.
    if low:find(";", 1, true) or low:find("[,.!?]%s+then%s+")
        or low:find("[,.!?]%s+and%s+then%s+") or low:find("%?%s+%S") then return end
    -- GEMINI FIX-843 (live 1064985): "get Admiral Jackson on the radio and consult her ..." binds the hailed officer to the consult pronoun.
    local hailLead = low:match("^get%s+()") or low:match("^call%s+()") or low:match("^hail%s+()")
        or low:match("^contact%s+()") or low:match("^reach%s+()") or low:match("^raise%s+()")
    if hailLead and not low:match("^get%s+us%f[%A]") and not low:match("^get%s+back%f[%A]")
        and not low:match("^call%s+off%f[%A]") and not low:match("^call%s+back%f[%A]") then
        local tailRaw, tailLow = raw:sub(hailLead), low:sub(hailLead)
        local joinA, joinB = tailLow:find(",?%s+and%s+")
        if joinA then
            local leadWho = cleanConsultWho(tailRaw:sub(1, joinA - 1))
            local subRaw = tailRaw:sub(joinB + 1)
            local subLow = subRaw:lower()
            local isConsultSub = false
            for _, phrase in ipairs(CONSULTSTART) do
                if subLow:sub(1, #phrase) == phrase then isConsultSub = true; break end
            end
            if isConsultSub and leadWho ~= "" and not leadWho:lower():find(" to ", 1, true) then
                local subWho, subQ, subHold = consultWordsSingle(subRaw, speaker)
                if subWho then
                    local sw = subWho:lower()
                    if sw == "her" or sw == "him" or sw == "them" then subWho = leadWho end
                    return subWho, subQ, hold ~= nil or subHold
                end
            end
        end
    end
    for _, phrase in ipairs(CONSULTSTART) do
        if low:sub(1, #phrase) == phrase then
            local words, lower = raw:sub(#phrase + 1), low:sub(#phrase + 1)
            local cut, ending = lower:find(":%s*")
            for _, keyword in ipairs(CONSULTQUERY) do
                local i = lower:find(keyword, 1, true)
                if i and (not cut or i < cut) then cut, ending = i, i end
            end
            local about = lower:find(" about ", 1, true)
            if about and (not cut or about < cut) then cut, ending = about, about + 6 end
            local advice = lower:find(" for advice", 1, true)
            if advice and (not cut or advice < cut) then cut, ending = advice, advice + 10 end
            if phrase == "ask " and (not cut or (lower:sub(cut, cut) == ":" and not lower:find("?", 1, true))) then
                if not A.CourierIsReask(raw) or lower:find(" to ", 1, true) then
                    return  -- "ask her to attack" is a directive
                end
            end
            local rawWho = (cut and words:sub(1, cut - 1) or words):gsub("[%s%.,!?]+$", "")
            if rawWho:lower():find(" to ", 1, true) or rawWho == "" then return end
            local who = cleanConsultWho(rawWho)
            if who == "" then return end
            local question = cut and words:sub(ending + 1):match("^%s*(.-)%s*$") or ""
            if advice and advice == cut then question = question:gsub("^[Oo][Nn]%s+", "") end
            return who, question, hold ~= nil
        end
    end
end

local function consultWords(text, speaker)
    local who, question, hold = consultWordsSingle(text, speaker)
    if who then return who, question, hold end
    local raw = tostring(text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
    if raw:find("[\"'`;]") or raw:lower():find("%f[%a]then%f[%A]") then return end
    local pre, rest = raw:match("^([^%.!?]+)[%.!]%s+(.+)$")
    if not pre or not rest then return end
    local plow = pre:lower()
    if plow:find("%f[%a]not%f[%A]") or plow:find("don't", 1, true) or plow:find("%f[%a]never%f[%A]") then return end
    if plow:match("^that was ") or plow:match("^it was ") or plow:match("^things have ") or plow:match("^the situation ") then
        return consultWordsSingle(rest, speaker)
    end
end

local recentConsultFacts

local function consultTarget(text, ctx, card)
    local speaker = tostring(ctx and ctx.target or ""):lower():gsub("%s+", " "):match("^%s*(.-)%s*$")
    local who, question, hold = consultWords(text, speaker)
    if not who then return end
    local wlow = who:lower()
    if wlow == "her" or wlow == "him" or wlow == "them" then
        local c = card or A._lastCard
        local cands = recentConsultFacts and recentConsultFacts(c) or {}
        local resolvedFrom, seenFrom = nil, {}
        for _, entry in ipairs(cands) do
            local from = entry.t and entry.t:match("^Radio consultation reply from ([^:]+):")
            if from and from ~= "" then
                local person = splitRankAndPerson(from)
                local key = (person ~= "" and person or from):lower()
                if not seenFrom[key] then
                    seenFrom[key] = true
                    if resolvedFrom == nil then resolvedFrom = from else resolvedFrom = false end
                end
            end
        end
        if resolvedFrom and resolvedFrom ~= false then
            who = resolvedFrom
        else
            return nil, nil, "the officer you asked me to consult could not be identified", hold
        end
    end
    local target = A.CourierRecipient(who, ctx)
    if not target then return nil, nil, "the officer you asked me to consult could not be identified", hold end
    if target.k ~= "ship" and target.k ~= "superior" then return end
    return target, question, nil, hold
end

-- Recognize the consultation and its independently stated Hold even if the model omits the message.
function A.CourierConsultIntent(text, ctx, card)
    local target, question, refused, hold = consultTarget(text, ctx, card)
    local message
    if target and question and question ~= "" then
        message = { verb = "message", to = target.person or target.id or "superior", text = question }
    end
    local superior = target and target.corps and target.person
    return target ~= nil or refused ~= nil, hold, message, refused, superior
end

-- Returns the player-bound recipient and question, or a refusal for a recognized but unsafe match.
-- Nil without a refusal leaves existing carry and directive orders alone.
function A.CourierConsultOrder(text, recipient, ctx, fallback, card)
    local target, question, refused = consultTarget(text, ctx, card)
    if not target then return nil, nil, refused end
    if not recipient then return nil, nil, "I could not match this message to the officer you asked me to consult" end
    if target.k ~= recipient.k or (target.k == "ship" and target.id ~= recipient.id)
        or (target.person and recipient.person and (splitRankAndPerson(target.person)):lower() ~= (splitRankAndPerson(recipient.person)):lower()) then
        return nil, nil, "the message names someone other than the officer you asked me to consult"
    end
    question = A.CourierClean(question ~= "" and question or fallback)
    if question == "" then return nil, nil, "I need the question you want me to ask" end
    return target, question
end

-- pure: "k=v|k=v" -> table; values may themselves contain '=' (first '=' splits), never '|'
function A.CourierParse(param)
    local t = {}
    for pair in tostring(param or ""):gmatch("([^|]+)") do
        local eq = pair:find("=", 1, true)
        if eq then t[pair:sub(1, eq - 1)] = pair:sub(eq + 1) end
    end
    return t
end

-- pure: what the player wrote, made safe for the MD wire ('|' splits fields) and capped
function A.CourierClean(text, max)
    local s = tostring(text or ""):gsub("[|\r\n]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    max = max or A.COURIER.MSG_MAX
    if #s > max then s = s:sub(1, max) end
    return s
end

-- pure: the turn the recipient reads. A written message, carried by a named officer; the sender is not present.
function A.CourierText(ctx)
    local own = tostring(ctx.real_facid or "") == "player"
    local who = tostring(ctx.pname or "") ~= "" and tostring(ctx.pname) or nil
    local from = (who and (who .. ", ") or "") .. (own and "your commander," or "the commander of a foreign fleet,")
    return "[A WRITTEN MESSAGE, NOT A LIVE CONVERSATION. The sender is not here: " .. from .. " gave it to "
        .. tostring(ctx.cofficer or "an officer") .. " of the " .. tostring(ctx.cship or "courier") .. ", who flew to "
        .. tostring(ctx.csector or "your sector") .. " and handed it to you in person. You answer once, in writing, and "
        .. tostring(ctx.cofficer or "the courier") .. " carries your answer back. Address your answer to "
        .. (who or "the sender") .. ", not to " .. tostring(ctx.cofficer or "the courier") .. ", who only carries it."
        -- #821d SPEC-751: an order by letter is the commander's own order, exactly as if given in person
        .. (own and " It carries your commander's authority: orders in it are his orders, as if he gave them in person." or "")
        -- #821d a letter can be overtaken by events: he knows how old it is
        .. ((tonumber(ctx.cage) or 0) >= 10 and (" It was written " .. math.floor(tonumber(ctx.cage)) .. " minutes ago; things may have changed since.") or "")
        -- #823 "come back HERE" means where the commander was when he wrote it
        .. ((tostring(ctx.cfrom or "") ~= "") and (" It was written in " .. tostring(ctx.cfrom) .. ".") or "")
        -- #884 m9 a letter's words are the sender's, never the game's: the body (the carrying officer writes it from the player's
        -- words, and can write square brackets back in) loses its brackets, so nothing after the frame reads as a game note
        .. " Their words follow.]\n" .. ((A.PlayerLineClean and A.PlayerLineClean(ctx.cmsg))
            or (tostring(ctx.cmsg or ""):gsub("%[", "("):gsub("%]", ")")))
end

-- pure: the recipient's context from the MD wire (Open_chat's own fields + the courier's). The player's live surroundings
-- (his sector, the traffic and ships around him) are NOT the recipient's: the recipient is where the courier found him.
function A.CourierCtx(param)
    local ctx = A.CourierParse(param)
    ctx.courier = ctx.courier ~= "" and ctx.courier or nil
    -- the same renames the chat panel makes (aic_menu.lua, #347): display faction, resolved id, card key, seniority, role
    ctx.target = ctx.target_name
    ctx.faction = ctx.faction_id
    ctx.faction_id = ctx.real_facid
    ctx.seed = ctx.npc_seed
    ctx.skill = ctx.npc_skill
    ctx.role = ctx.npc_role or "officer"
    ctx.psector = ctx.csector or ctx.psector
    -- #821b HIS station's real buy offers, parsed exactly as the station at hand is (aic_supply.lua)
    if ctx.stn and ctx.offers and A.SupplyHereParse then
        ctx.supplyHere = A.SupplyHereParse("stn=" .. ctx.stn .. "|sname=" .. tostring(ctx.sname) .. "|fac=" .. tostring(ctx.fac)
            .. "|fname=" .. tostring(ctx.fname) .. "|offers=" .. ctx.offers)
    end
    ctx.nearby, ctx.traffic, ctx.pfleet, ctx.hostn, ctx.hostd, ctx.hostw, ctx.lockon = nil, nil, nil, nil, nil, nil, nil
    return ctx
end

-- pure: the comm the player reads when a courier's story ends -> title, body, priority | nil
function A.CourierReport(e)
    local kind, to, ship, off = tostring(e.kind or ""), tostring(e.to or "?"), tostring(e.ship or "?"), tostring(e.officer or "your courier")
    local post = ""
    if e.returnpost == "1" then
        post = "\n\n" .. off .. " has orders to return to the previous post."
    elseif e.returnpost == "2" then
        post = "\n\n" .. off .. " is already back at the previous post."
    end
    if kind == "reply" then
        local r = tostring(e.reply or "")
        if e.shipyardrecord == "1" and r == A.GOV_SHIPYARD_RECORD then
            return "SHIPYARD RECORD", r .. post, "normal", "Shipyard record"
        end
        if e.shipyardrecord == "1" and A.GOV_STATION_RECORD and r == A.GOV_STATION_RECORD then
            return "STATION RECORD", r .. post, "normal", "Station record"
        end
        if r == "" then
            return "COURIER BACK - " .. to, off .. " is back from " .. tostring(e.sector or "") .. ". " .. to
                .. " received your message and sent no answer." .. post, "normal"
        end
        return "REPLY - " .. to, r .. "\n\n(Carried back by " .. off .. " of the " .. ship .. ".)" .. post, "normal"
    elseif kind == "undelivered" then
        return "UNDELIVERED - " .. to, off .. " is back with your message still sealed: " .. tostring(e.why or "it could not be delivered") .. "." .. post, "normal"
    elseif kind == "lost" then
        return "COURIER LOST - " .. ship, "The " .. ship .. " was lost on the way to " .. to .. ". Your message never arrived.", "high"
    elseif kind == "lostback" then
        return "COURIER LOST - " .. ship, "The " .. ship .. " was lost on the way back. " .. to
            .. " had your message; whatever answer was given is lost with the ship.", "high"
    elseif kind == "expired" then
        return "COURIER OVERDUE - " .. ship, "The " .. ship .. " has not made it back to you. Its answer from " .. to .. " has not reached you.", "normal"
    end
    return nil
end

-- pure (623, live 622: a delivered message was shown as "CANCELLED - Cancelled before it finished"): the engine cancels the
-- courier's flight order at the hand-over. p = the order-end packet { cmdid = ship code, line }; delivered = { [ship code] =
-- { t = game seconds, to, sector } } -> the line as it should read, or nil (not a message step, not delivered, or long ago)
function A.CourierOrderEndPure(p, delivered, nowS)
    if type(p) ~= "table" or type(delivered) ~= "table" then return nil end
    local d = delivered[tostring(p.cmdid or "")]
    local head = tostring(p.line or ""):match("^(step %d+ message[^:]*): CANCELLED")
    if not (type(d) == "table" and head) then return nil end
    if (tonumber(nowS) or 0) - (tonumber(d.t) or 0) > 120 then return nil end
    return head .. ": FINISHED - the message was handed to " .. ((tostring(d.to or "") ~= "") and tostring(d.to) or "its reader")
        .. ((tostring(d.sector or "") ~= "") and (" in " .. tostring(d.sector)) or "") .. "; the answer comes back with the courier"
end
-- live: called by the tracker before it records an order end (aic_tracker.lua)
function A.CourierOrderEndFix(p)
    local line = A.CourierOrderEndPure(p, A._courierDelivered, (A.GameSeconds and A.GameSeconds()) or 0)
    if line then
        log("order end " .. tostring(p.cmdid) .. " read as delivered - the engine's cancel was the hand-over")
        p.line = line
    end
    return p
end

local requestAdvice

-- delivery: MD built the recipient's context (Open_chat, courier mode) after physical handover
local function onDeliver(_, param)
    local ctx = A.CourierCtx(param)
    if not ctx.courier then return end
    local id = ctx.courier
    A._courierDelivered = A._courierDelivered or {}   -- 623: the hand-over, for the order end that follows it
    A._courierDelivered[tostring(id)] = { t = (A.GameSeconds and A.GameSeconds()) or 0, to = tostring(ctx.target or ""), sector = tostring(ctx.csector or "") }
    log("DELIVERED " .. id .. " to " .. tostring(ctx.target) .. " (" .. tostring(ctx.real_facid) .. ") in " .. tostring(ctx.csector)
        .. (ctx.supplyHere and (" - his station " .. tostring(ctx.supplyHere.sname) .. ", " .. #ctx.supplyHere.offers .. " buy offer(s)") or ""))
    if ctx.cadvice and ctx.cadvice ~= "" then
        local function receipt(reply)
            pcall(AddUITriggeredEvent, "ai_influence", "courier_reply", {
                id = id, advice = ctx.cadvice, ok = reply ~= "" and 1 or 0, reply = reply,
            })
        end
        if tostring(ctx.npc_owned) ~= "1" or ctx.real_facid ~= "player" then receipt(""); return end
        requestAdvice({ id = ctx.cadvice, from = ctx.cofficer, to = ctx.target, sector = ctx.csector, question = ctx.cmsg, formation = ctx.formation }, true, receipt)
        return
    end
    if not A.SendDirectChat then return end
    local retried, done = false, false
    local function attempt()
        A.SendDirectChat(ctx, A.CourierText(ctx), function(ok, reply)
            if done then return end
            local r = ok and A.CourierClean(reply, A.COURIER.REPLY_MAX):gsub("^%s*%[[^%]]*%]%s*", "") or ""
            local retryable = (r == "") and (ok
                or reply == "[COMMS RELAY] The reply arrived garbled - nothing was ordered. Say it again."
                or reply == "[COMMS RELAY] No answer came through. Say it again.")
            if retryable and not retried then
                retried = true
                log("ANSWER " .. id .. " garbled or empty on first try - retrying once")
                attempt()
                return
            end
            done = true
            local finalOk = ok and r ~= ""
            pcall(function() AddUITriggeredEvent("ai_influence", "courier_reply", { id = id, ok = finalOk and 1 or 0, reply = r,
                shipyardrecord = (finalOk and ctx._officeRecord and r == ctx._officeRecord) and 1 or 0 }) end)
            log("ANSWER " .. id .. (finalOk and (": " .. r:sub(1, 160)) or " - no answer (the model failed)"))
        end)
    end
    attempt()
end

-- the courier's story, told as the engine writes it
local function onEvent(_, param)
    local e = A.CourierParse(param)
    if e.kind == "sent" then
        local seed = tostring(e.oseed or "")
        if seed ~= "" and A.KnowMint then
            local text = "a message for " .. tostring(e.to) .. " (" .. tostring(e.sector) .. "): " .. tostring(e.msg)
            A.KnowMint("courier:" .. tostring(e.id) .. ":" .. tostring(A.GameDay and A.GameDay() or 0), text,
                A.KnowValueOf and A.KnowValueOf(e.msg) or "routine", { "npc" .. seed:gsub("%-", "m") }, "carried")
        end
        if A.TrackerWords then pcall(A.TrackerWords, "conv", "you -> " .. tostring(e.to) .. " (by courier)", tostring(e.msg)) end
        return
    end
    local title, body, pri, recordSender = A.CourierReport(e)
    if not title then return end
    -- CLAUDE VOICE-ALL V7 (AGENT-WAYS): the second-in-command reports what came of the commander's letter
    -- CLAUDE 854 (AGENT-WAYS, live 853): a reply or an undelivered letter is told by the officer who carried it - the second-in-command was
    -- Jackson herself, who read her own answer back as "the courier confirms Selton remains at Argon Prime"
    local cOff = tostring(e.officer or "")
    local carrier = not recordSender and (e.kind == "reply" or e.kind == "undelivered") and cOff ~= "" and A.VoiceFrom
        and { name = cOff, role = "captain of the " .. tostring(e.ship or "?") .. ", who carried the commander's letter to " .. tostring(e.to or "?"), officer = true } or nil
    local carried = carrier and A.VoiceFrom(carrier, title, body, pri, "", "You carried the commander's letter to " .. tostring(e.to or "?") .. " and are back. Tell the commander"
        .. " what came of it in your own words, keeping to what " .. tostring(e.to or "?") .. " said; their exact words stay on record beneath."
        .. " You are the one speaking: do not sign with their name.", tostring(e.to or "Courier"))
    if recordSender or not (carried or (not carrier and A.VoicePersonnel and A.VoicePersonnel(title, body, pri, "", "A courier carried the commander's letter, and you are reporting what came of it.", nil, tostring(e.to or "Courier")))) then
        pcall(function() AddUITriggeredEvent("ai_influence", "comms_incoming", { title = title, body = body, sender = recordSender or tostring(e.to or "Courier"),
            priority = pri, cmdid = "" }) end)
    end
    log("REPORT " .. tostring(e.kind) .. " " .. tostring(e.id) .. ": " .. title)
end

-- DEC-192: a native officer consultation asks for advice only. Never feed its answer to SendDirectChat.
-- The native request id is unique across branches; the current UI guards repeated deliveries and callbacks.
local consults, recentConsults, consultSlot = {}, {}, 0

local function consultationAnswer(raw)
    if type(raw) ~= "string" then return "", type(raw) end
    local rawTrim = raw:match("^%s*(.-)%s*$")
    local bodyText = rawTrim:match(".*<|channel|>final<|message|>(.*)$") or rawTrim
    local text = bodyText:gsub("<|[^|]*|>", " "):match("^%s*(.-)%s*$")
    if rawTrim:find("[{}%[%]`]") then
        local ok, body
        if A.DecodeJsonLoose then
            local okL, dec, repaired = pcall(A.DecodeJsonLoose, rawTrim)
            if okL and type(dec) == "table" and not repaired then ok, body = true, dec end
        end
        if not ok and A.DecodeJsonObject and text:find("[{}%[%]`]") then ok, body = pcall(A.DecodeJsonObject, rawTrim) end
        if ok and type(body) == "table" then
            local answer, shape = "", {}
            for _, key in ipairs({"answer", "reply", "advice"}) do
                local value = body[key]
                if value ~= nil then
                    shape[#shape + 1] = key .. "=" .. type(value)
                    if type(value) == "string" then
                        local cleaned = A.CourierClean(value, A.COURIER.REPLY_MAX)
                        if answer ~= "" and cleaned ~= "" and answer ~= cleaned then return "", "conflicting text fields" end
                        if cleaned ~= "" then answer = cleaned end
                    end
                end
            end
            return answer, #shape > 0 and table.concat(shape, ",") or "no recognized text field"
        elseif text:find("[{}%[%]`]") then
            return "", "malformed structure"
        end
    end
    -- Advice is displayed as text. A malformed structured response must never be printed as advice.
    local labelled = text:match("^[Aa][Dd][Vv][Ii][Cc][Ee]:%s*(.*)$")
    if labelled or text:match("[.!?]$") then
        return A.CourierClean(labelled or text, A.COURIER.REPLY_MAX), "text"
    end
    return "", "unlabelled incomplete text"
end

-- A consultation can ask what to say to a third party. Otherwise reply-writing directions
-- are not the consulted officer's own assessment (live 798). Tactical imperatives remain advice.
local function adviceIsCoaching(answer, question)
    local line = answer:lower():gsub("^advice:%s*", ""):gsub("^you should ", "")
    local addressee = line:match("^tell (%a+) that%f[%A]")
    local dictated = addressee == "him" or addressee == "her" or addressee == "them"
    if not (dictated or line:match("^respond that%f[%A]") or line:match("^reply that%f[%A]")) then return false end
    local ask = question:lower()
    local wh, aux, subject, verb = ask:match("(%f[%a]what)%s+(%a+)%s+(%a+)%s+(%a+)")
    if not wh then wh, aux, subject, verb = ask:match("(%f[%a]how)%s+(%a+)%s+(%a+)%s+(%a+)") end
    local wantsWording = (aux == "should" or aux == "do" or aux == "can") and (subject == "i" or subject == "we")
        and (verb == "say" or verb == "tell" or verb == "reply" or verb == "respond" or verb == "answer")
    return not wantsWording
end

requestAdvice = function(q, carried, deliver)
    local id = q.id or ""
    if #id > 64 or not id:match("^[%w_%-]+$") or consults[id] then return end
    local from, to = A.CourierClean(q.from, 100), A.CourierClean(q.to, 100)
    local sector, question = A.CourierClean(q.sector, 100), A.CourierClean(q.question)
    if from == "" or to == "" or sector == "" or question == "" then return end

    if q.fromseed and A.RankTitleForSeed then
        local ok, rank = pcall(A.RankTitleForSeed, q.fromseed)
        if ok and type(rank) == "string" and rank ~= "" then from = rank .. " " .. from end
    end
    local formation = A.CourierClean(q.formation, 240)
    consults[id] = true
    local settled = false
    local function finish(reply)
        if settled then return end
        settled = true
        consultSlot = consultSlot % 64 + 1
        local earlier = recentConsults[consultSlot]
        if earlier then consults[earlier] = nil end
        recentConsults[consultSlot] = id
        deliver(reply)
    end
    if not A.SendDirect then finish(""); return end
    local msgs = {
        { role = "system", content = "You are officer " .. to .. " aboard a ship in " .. sector
            .. ". " .. from .. (carried and " sent you the written question below." or " is asking you the question below by comms.")
            .. " Answer them directly in the first person. Give your own assessment and the reason for it, in words they can quote."
            .. " Do not coach anyone on how to write your reply. Use only facts from this exchange. If you lack a report, say so."
            .. " Your recommendation issues no order. Do not claim that any action has been taken."
            .. ' Return just your spoken or written answer, beginning with "Advice: ".' },
        { role = "user", content = from .. (carried and " asks by letter: " or " asks by comms: ") .. question
            .. (formation ~= "" and ("\n" .. from .. " added this observation: " .. formation) or "") },
    }
    local retried = false
    local function sendAsk(tag)
        local sent = pcall(A.SendDirect, msgs, { cat = "reports", owed = "O3", bg = true, top = true, what = tag, max_tokens = 240 }, function(ok, raw, _, err)
            if settled then return end
            if A.LlmHeld and A.LlmHeld(err) then
                if err ~= A.LLM_PARKED then finish("") end
                return
            end
            local answer = ""
            if ok then
                local shape
                answer, shape = consultationAnswer(raw)
                if adviceIsCoaching(answer, question) then answer, shape = "", "reply-writing directions" end
                if answer == "" then
                    log("CONSULT unreadable id=" .. id .. " shape=" .. shape .. " bytes=" .. (type(raw) == "string" and #raw or 0))
                end
            end
            if answer == "" and carried and not retried then
                retried = true
                log("CONSULT " .. id .. " unreadable or empty on carried letter - retrying once")
                sendAsk(id .. ":retry")
                return
            end
            finish(answer)
        end)
        if not sent then finish("") end
    end
    sendAsk(id)
end

local function onConsult(_, param)
    local q = A.CourierParse(param)
    local fromSeed, toSeed = q.fromseed or "", q.toseed or ""
    if not fromSeed:match("^%-?%d+$") or not toSeed:match("^%-?%d+$") or tonumber(fromSeed) == tonumber(toSeed) then return end
    requestAdvice(q, false, function(reply)
        pcall(AddUITriggeredEvent, "ai_influence", "courier_consult_reply", {
            id = q.id, fromseed = fromSeed, toseed = toSeed, ok = reply ~= "" and 1 or 0, reply = reply,
        })
    end)
end

-- DEC-192: only engine-accepted carriage has the effects of the player's ordinary ship order.
local pendingQuestions, questionTurns, questionSlot = {}, {}, 0
function A.CourierRememberQuestion(turn, seed, words)
    if type(turn) ~= "string" or turn == "" or type(seed) ~= "string" or not seed:match("^%-?%d+$") then return end
    questionSlot = questionSlot % 32 + 1
    local old = questionTurns[questionSlot]
    if old then pendingQuestions[old] = nil end
    questionTurns[questionSlot] = turn
    pendingQuestions[turn] = { seed = seed, words = words }
end

function A.CourierForgetQuestion(turn)
    if turn then pendingQuestions[turn] = nil end
end

local function onQuestionOutcome(_, param)
    local q = A.CourierParse(tostring(param or ""):match("^(.-)|lines="))
    if (q.consult ~= "waiting" and q.consult ~= "carried") or q.auto ~= "0" or q.own ~= "player" then return end
    local pending = pendingQuestions[q.turn]
    if not pending or pending.seed ~= q.seed then return end
    pendingQuestions[q.turn] = nil
    if q.consult ~= "carried" then return end
    if A.BypassOnPlayerOrder then pcall(A.BypassOnPlayerOrder, { seed = q.seed }, pending.words) end
end

local rememberedConsults, rememberRing, rememberSlot = {}, {}, 0
local function unescapeConsultField(s)
    return tostring(s or ""):gsub("%%(%x%x)", function(code)
        if code == "25" then return "%" end
        if code == "7C" or code == "7c" then return "|" end
    end)
end
local function onConsultRemember(_, param)
    local prefix, reply = tostring(param or ""):match("^(.-)|reply=(.*)$")
    if not prefix or not reply or reply == "" then return end
    local q = A.CourierParse(prefix)
    local id, seed = q.id or "", q.seed or ""
    if id == "" or #id > 64 or not id:match("^[%w_%-]+$") or rememberedConsults[id] then return end
    if not seed:match("^%-?%d+$") or not q.to or q.to == "" then return end
    local to = A.CourierClean(unescapeConsultField(q.to), 100)
    local cleanQ = q.q and A.CourierClean(unescapeConsultField(q.q), 240) or ""
    local cleanReply = A.CourierClean(reply, A.COURIER.REPLY_MAX)
    if to == "" or cleanReply == "" then return end
    rememberSlot = rememberSlot % 64 + 1
    local old = rememberRing[rememberSlot]
    if old then rememberedConsults[old] = nil end
    rememberRing[rememberSlot] = id
    rememberedConsults[id] = true
    local fact = ("Radio consultation reply from " .. to .. ": " .. cleanReply):sub(1, 420)
    local tok = "npc" .. seed:gsub("%-", "m")
    local nowSec = A.GameSeconds and tonumber(A.GameSeconds()) or 0
    local function stampFact(card)
        A.AddCardFact(card, fact, "game_observed", 14, "report")
        for i = #(card.facts or {}), 1, -1 do
            local f = card.facts[i]
            if f and f.t == fact then
                f.consult = true
                f.consult_id = id
                if cleanQ ~= "" then f.consult_q = cleanQ end
                if nowSec > 0 then f.consult_t = nowSec end
                break
            end
        end
    end
    if A.WithCard and A.AddCardFact then
        pcall(A.WithCard, tok, stampFact)
    elseif A.LoadCard and A.StoreCard and A.AddCardFact then
        pcall(A.LoadCard, tok, function(card)
            card = type(card) == "table" and card or (A.NewCard and A.NewCard() or {})
            stampFact(card)
            A.StoreCard(tok, card)
        end)
    end
    log("CONSULT REMEMBER " .. id .. " seed=" .. seed .. " from=" .. to)
end

-- GEMINI FIX-815/819/849: keep up to 2 recent (<= 60 game min) answered radio consultation replies visible in
-- memory.player AND attach them right on the player's line (#569d method), distinguishing SAME-question answers
-- from DIFFERENT earlier questions so an old consult record never hijacks a new question.
local CONSULT_PIN_PREFIX = "Radio consultation reply from "
local CONSULT_PIN_WINDOW_S = 3600
local CONSULT_ASK_CUES = {
    "answer", "reply", "replied", "respon", "advis", "advice", "recommend", "consult",
    "hear back", "heard back", "heard from", "word from", "what did ", "what does ",
    "comms", "radio", "admiral", "superior",
}
local CONSULT_TOPIC_STOP = {
    the = true, ["and"] = true, ["for"] = true, are = true, but = true, ["not"] = true,
    you = true, your = true, our = true, her = true, his = true, their = true, them = true,
    they = true, she = true, him = true, this = true, that = true, these = true, those = true,
    with = true, from = true, into = true, over = true, under = true, about = true,
    whether = true, what = true, when = true, where = true, which = true, ["while"] = true,
    should = true, would = true, could = true, shall = true, will = true, can = true,
    may = true, might = true, must = true, have = true, has = true, had = true,
    does = true, did = true, done = true, been = true, being = true, were = true, was = true,
    keep = true, keeps = true, keeping = true, kept = true, still = true, here = true,
    there = true, right = true, now = true, ["then"] = true, just = true, only = true,
    also = true, very = true, more = true, most = true, some = true, any = true, all = true,
    each = true, both = true, same = true, other = true, another = true, such = true,
    than = true, too = true, out = true, off = true, back = true, down = true, away = true,
    advice = true, advise = true, advises = true, advised = true, think = true, thinks = true,
    thought = true, recommend = true, recommends = true, recommended = true, answer = true,
    reply = true, question = true, comms = true, radio = true, please = true,
    tell = true, tells = true, told = true, say = true, says = true, said = true,
    captain = true, admiral = true, commander = true, commodore = true, general = true,
    governor = true, lieutenant = true, ensign = true, chief = true, officer = true,
    superior = true, ship = true, ships = true, vessel = true, vessels = true,
}
local CONSULT_LOC_WORDS = {
    argon = true, prime = true, void = true, hatikvah = true, hatikvahs = true, choice = true,
    black = true, hole = true, sun = true, grand = true, exchange = true, heretic = true,
    heretics = true, morning = true, star = true, second = true, contact = true, silent = true,
    witness = true, pious = true, mists = true, trinity = true, sanctum = true, hewa = true,
    hewas = true, twin = true, profit = true, center = true, bright = true, promise = true,
    eighteen = true, billion = true, earth = true, mars = true, jupiter = true, saturn = true,
    neptune = true, pluto = true, asteroid = true, belt = true, oort = true, cloud = true,
    sector = true,
}
local function stemTopicWord(w)
    if w:match("^%d+$") or #w < 5 then return w end
    local stem = w
    if stem:sub(-3) == "ing" and #stem >= 6 then
        stem = stem:sub(1, -4)
        if #stem >= 4 and stem:sub(-1) == stem:sub(-2, -2) and stem:sub(-1) ~= "l" and stem:sub(-1) ~= "s" then
            stem = stem:sub(1, -2)
        end
    elseif stem:sub(-2) == "ed" and #stem >= 5 then
        stem = stem:sub(1, -3)
    elseif stem:sub(-2) == "es" and #stem >= 5 then
        stem = stem:sub(1, -3)
    elseif stem:sub(-1) == "s" and stem:sub(-2) ~= "ss" and stem:sub(-2) ~= "us" and stem:sub(-2) ~= "is" then
        stem = stem:sub(1, -2)
    end
    return stem
end
local function consultContextSets(ctx)
    local ignore, loc = {}, {}
    for k in pairs(CONSULT_LOC_WORDS) do loc[k] = true end
    if type(ctx) == "table" then
        for _, field in ipairs({ "target", "supname", "cmdname", "superior", "npc_ship", "ship", "npc_shipid" }) do
            for w in tostring(ctx[field] or ""):lower():gsub("'s%f[%A]", ""):gmatch("[%a%d]+") do
                if #w >= 3 then ignore[w] = true; ignore[stemTopicWord(w)] = true end
            end
        end
        for _, field in ipairs({ "psector", "nsector", "ksecs" }) do
            for w in tostring(ctx[field] or ""):lower():gsub("'s%f[%A]", ""):gmatch("[%a%d]+") do
                if #w >= 3 then loc[w] = true; loc[stemTopicWord(w)] = true end
            end
        end
    end
    return ignore, loc
end
local function consultTopicExtract(s, ignore, loc)
    local list, set, locSet, nonLocN = {}, {}, {}, 0
    local cleaned = tostring(s or ""):lower():gsub("'s%f[%A]", "")
    for w in cleaned:gmatch("[%a%d]+") do
        if (#w >= 3 or w:match("^%d+$")) and not CONSULT_TOPIC_STOP[w] and not ignore[w] then
            local sw = stemTopicWord(w)
            if (#sw >= 3 or sw:match("^%d+$")) and not CONSULT_TOPIC_STOP[sw] and not ignore[sw] and not set[sw] then
                set[sw] = true
                list[#list + 1] = sw
                if loc[w] or loc[sw] then locSet[sw] = true else nonLocN = nonLocN + 1 end
            end
        end
    end
    return list, set, locSet, nonLocN
end
function A.CourierConsultMatchesQuestion(entry, askedQ, ctx)
    if type(entry) ~= "table" then return false end
    local qStr = tostring(askedQ or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if qStr == "" then return true end
    local ignore, loc = consultContextSets(ctx)
    local qList, qSet, qLoc = consultTopicExtract(qStr, ignore, loc)
    if #qList == 0 then return true end
    local storedQ = type(entry.q) == "string" and entry.q:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if storedQ ~= "" then
        local eList, eSet, eLoc = consultTopicExtract(storedQ, ignore, loc)
        if #eList > 0 then
            local totalOv, nonLocOv, locOv = 0, 0, 0
            for _, tok in ipairs(qList) do
                if eSet[tok] then
                    totalOv = totalOv + 1
                    if qLoc[tok] or eLoc[tok] then locOv = locOv + 1 else nonLocOv = nonLocOv + 1 end
                end
            end
            if nonLocOv < 1 then return false end
            if next(qLoc) ~= nil and next(eLoc) ~= nil and locOv < 1 then return false end
            return (3 * totalOv) >= (#qList + #eList)
        end
    end
    local replyBody = tostring(entry.t or ""):match("^Radio consultation reply from [^:]+:%s*(.*)$") or tostring(entry.t or "")
    local _, rSet, rLoc = consultTopicExtract(replyBody, ignore, loc)
    local totalOv, nonLocOv, locOv = 0, 0, 0
    for _, tok in ipairs(qList) do
        if rSet[tok] then
            totalOv = totalOv + 1
            if qLoc[tok] or rLoc[tok] then locOv = locOv + 1 else nonLocOv = nonLocOv + 1 end
        end
    end
    if nonLocOv < 1 then return false end
    if next(qLoc) ~= nil and next(rLoc) ~= nil and locOv < 1 then return false end
    return nonLocOv >= 2 or (2 * totalOv) >= #qList
end

recentConsultFacts = function(card)
    if type(card) ~= "table" or type(card.facts) ~= "table" then return {} end
    local nowSec = A.GameSeconds and tonumber(A.GameSeconds()) or 0
    local nowDay = A.GameDay and tonumber(A.GameDay()) or 0
    local cands = {}
    for i = #card.facts, 1, -1 do
        local f = card.facts[i]
        if type(f) == "table" and type(f.t) == "string" and f.t ~= ""
           and f.p == "game_observed" and f.c == "report"
           and (f.consult == true or f.t:sub(1, #CONSULT_PIN_PREFIX) == CONSULT_PIN_PREFIX) then
            local ct = tonumber(f.consult_t) or 0
            local fresh = false
            if ct > 0 and nowSec > 0 then
                fresh = (nowSec >= ct and (nowSec - ct) <= CONSULT_PIN_WINDOW_S)
            else
                local fd = tonumber(f.d) or 0
                fresh = (nowDay >= fd and (nowDay - fd) <= 1)
            end
            if fresh then
                local cq = (type(f.consult_q) == "string" and f.consult_q ~= "") and f.consult_q or nil
                cands[#cands + 1] = { t = f.t, q = cq, ct = ct, idx = i }
            end
        end
    end
    table.sort(cands, function(a, b)
        if a.ct ~= b.ct then return a.ct > b.ct end
        return a.idx > b.idx
    end)
    return cands
end
function A.CourierWithRecentConsultFacts(card, relevantFacts)
    if type(card) ~= "table" or type(card.facts) ~= "table" or type(relevantFacts) ~= "table" then
        return relevantFacts
    end
    local prose = A.FactForDisplay or tostring
    local function norm(s)
        local ok, p = pcall(prose, tostring(s or ""))
        local txt = ok and p and tostring(p) or tostring(s or "")
        return txt:lower():gsub("^%s+", ""):gsub("[%s%.!]+$", "")
    end
    local seen = {}
    for _, line in ipairs(relevantFacts) do
        local raw = tostring(line or "")
        seen[raw] = true
        seen[norm(raw)] = true
    end
    local cands = recentConsultFacts(card)
    local pinned = {}
    for _, c in ipairs(cands) do
        if #pinned >= 2 then break end
        local n = norm(c.t)
        if not seen[c.t] and not seen[n] then
            seen[c.t], seen[n] = true, true
            pinned[#pinned + 1] = c.t
        end
    end
    if #pinned == 0 then return relevantFacts end
    local out = {}
    for _, line in ipairs(pinned) do out[#out + 1] = line end
    for _, line in ipairs(relevantFacts) do out[#out + 1] = line end
    return out
end
function A.CourierConsultReplyLine(card, text, ctx)
    if type(card) ~= "table" or type(ctx) ~= "table" or ctx.courier then return nil end
    if tostring(ctx.npc_owned or ctx.owned or "") ~= "1" or tostring(ctx.role or "") ~= "captain" then return nil end
    local cands = recentConsultFacts(card)
    if #cands == 0 then return nil end
    local low = tostring(text or ""):lower()
    local asked = false
    for _, cue in ipairs(CONSULT_ASK_CUES) do
        if low:find(cue, 1, true) then asked = true; break end
    end
    local hits, hitEntries = {}, {}
    for _, c in ipairs(cands) do
        if #hits >= 2 then break end
        local matched = asked
        if not matched then
            local from = c.t:match("^Radio consultation reply from ([^:]+):")
            if from then
                for w in from:lower():gmatch("%a+") do
                    if #w >= 4 and low:find(w, 1, true) then matched = true; break end
                end
            end
        end
        if matched then
            hits[#hits + 1] = c.t
            hitEntries[#hitEntries + 1] = c
        end
    end
    if #hits == 0 then return nil end
    if A.CourierIsReask and A.CourierIsReask(text) then
        return "EARLIER CONSULTATION ON YOUR RECORD (the commander is explicitly asking you to check AGAIN now in case it changed): "
            .. table.concat(hits, " | ")
            .. " Do NOT repeat this earlier answer as if it were fresh; either send a new 'message' order step or refuse plainly."
    end
    local target, askedQ = consultTarget(text, ctx, card)
    if target and type(askedQ) == "string" and askedQ ~= "" then
        local sameQ = false
        for _, c in ipairs(hitEntries) do
            if A.CourierConsultMatchesQuestion(c, askedQ, ctx) then
                sameQ = true; break
            end
        end
        if not sameQ then
            local firstQ = ""
            local labelled = {}
            for _, c in ipairs(hitEntries) do
                if firstQ == "" and c.q and c.q ~= "" then firstQ = c.q end
                labelled[#labelled + 1] = (c.q and c.q ~= "") and ('[answered "' .. c.q .. '"] ' .. c.t) or c.t
            end
            return "EARLIER CONSULTATION ON YOUR RECORD (answered a DIFFERENT earlier question"
                .. (firstQ ~= "" and (': "' .. firstQ .. '"') or "")
                .. " - NOT the Commander's new question): "
                .. table.concat(labelled, " | ")
                .. " This recorded reply does NOT answer the new question just asked. Do NOT claim they confirmed or answered the new question; send a new 'message' order step for the new question (or refuse plainly) and wait for their reply."
        end
    end
    return "ANSWERED CONSULTATION ON YOUR RECORD: " .. table.concat(hits, " | ")
        .. " You ALREADY HAVE this reply. Give this actual answer now; any earlier turn where you said they had not replied or only acknowledged is out of date."
end

function A.CourierCloudFacts(facts, ctx, card, text)
    if type(facts) ~= "table" or type(ctx) ~= "table" or ctx.courier then return facts end
    local c = card or A._lastCard
    local cands = type(c) == "table" and recentConsultFacts(c) or {}
    local consultedNames = {}
    for _, entry in ipairs(cands) do
        local from = entry.t and entry.t:match("^Radio consultation reply from ([^:]+):")
        if from and from ~= "" then
            local person = splitRankAndPerson(from)
            local nm = person ~= "" and person or from
            consultedNames[nm:lower()] = nm
        end
    end
    local officers = {}
    for _, r in ipairs(chainOwnRows(ctx)) do
        if r.pilot and r.pilot ~= "" then
            officers[#officers + 1] = {
                name = r.pilot,
                id = r.id,
                title = (r.title and r.title ~= "") and r.title or nil,
                superior = r.superior == true,
                consulted = consultedNames[r.pilot:lower()] ~= nil or nil,
            }
        end
    end
    if #officers > 0 then facts.officers = officers end
    if #cands > 0 then
        local checkQ = nil
        if type(text) == "string" and text ~= "" and not (A.CourierIsReask and A.CourierIsReask(text)) then
            local target, askedQ = consultTarget(text, ctx, c)
            if target and type(askedQ) == "string" and askedQ ~= "" then
                checkQ = askedQ
            end
        end
        local ans, seen = {}, {}
        for _, entry in ipairs(cands) do
            local from = entry.t and entry.t:match("^Radio consultation reply from ([^:]+):")
            if from and from ~= "" and (not checkQ or A.CourierConsultMatchesQuestion(entry, checkQ, ctx)) then
                local person = splitRankAndPerson(from)
                local nm = person ~= "" and person or from
                local k = nm:lower()
                if not seen[k] then
                    seen[k] = true
                    ans[#ans + 1] = nm
                end
            end
        end
        if #ans > 0 then facts.answered_consults = ans end
    end
    return facts
end

-- GEMINI FIX-823/849: when the player asks to consult an officer whose recent answered radio consultation
-- for the SAME question is already on record and the officer relays that answer without sending a duplicate
-- message step, preserve her reply instead of overwriting it with "I have not sent the question."
-- Controls: no answer on record, a different question, a different officer's answer, or a false "I sent it" claim still fall back.
local CONSULT_RANK_WORDS = {
    admiral = true, captain = true, commander = true, commodore = true,
    general = true, governor = true, lieutenant = true, ensign = true,
    chief = true, officer = true, manager = true, pilot = true, wing = true,
    fleet = true, superior = true,
    your = true, their = true, comms = true, radio = true, letter = true,
    courier = true, message = true, direct = true, ship = true, vessel = true,
    flagship = true, over = true, with = true, from = true,
}
-- GEMINI FIX-830 (FIX 724e90d3): split active (future/present) send claims from completed (past) send claims.
-- Active send claims with 0 message steps ALWAYS trigger unsent fallback (never exempted by an earlier answer).
local CONSULT_ACTIVE_SEND_CUES = {
    "sending a message", "sending the question", "sending your question", "sending word", "sending comms to",
    "messaging ", "will message", "i'll message", "will send", "i'll send",
    "i will ask", "i'll ask", "will ask ", "i am asking", "i'm asking",
    "i will check with", "i'll check with", "will check with",
    "i will contact", "i'll contact", "will contact", "contacting ",
    "i will reach out", "i'll reach out", "reaching out to",
    "hailing ", "transmitting ", "relaying your question", "dispatching a courier",
    "on the comms to", "opening comms to",
}
-- Completed send claims are kept ONLY when the matched officer's recorded answer is also referenced in the reply.
local CONSULT_COMPLETED_SEND_CUES = {
    "sent the question", "sent your question", "sent a message", "sent word",
    "have sent", "i've sent", "have messaged", "i've messaged",
}
local CONSULT_ANSWER_REF_CUES = {
    "replied", "answered", "responded", "advised", "on record",
    "told me", "reported back", "she said", "he said", "they said",
}
local function consultNameTokens(s)
    local out = {}
    for w in tostring(s or ""):lower():gmatch("%a+") do
        if #w >= 4 and not CONSULT_RANK_WORDS[w] then out[w] = true end
    end
    return out
end
function A.CourierAnsweredOnRecord(card, text, ctx, consultMessage, reply)
    if type(card) ~= "table" or type(ctx) ~= "table" or ctx.courier then return false end
    if tostring(ctx.npc_owned or ctx.owned or "") ~= "1" or tostring(ctx.role or "") ~= "captain" then return false end
    if A.CourierIsReask and A.CourierIsReask(text) then return false end
    if type(reply) ~= "string" or not reply:find("%S") then return false end
    local cands = recentConsultFacts(card)
    if #cands == 0 then return false end
    local speaker = tostring(ctx.target or ""):lower():gsub("%s+", " "):match("^%s*(.-)%s*$")
    local who, askedQ = consultWords(text, speaker)
    local targetStr = type(consultMessage) == "table" and tostring(consultMessage.to or "") or ""
    local targetLow = targetStr:lower():gsub("^%s+", ""):gsub("%s+$", "")
    local wantToks = {}
    if who and who ~= "" then
        for w in pairs(consultNameTokens(who)) do wantToks[w] = true end
    end
    if next(wantToks) == nil and targetLow ~= "" and targetLow ~= "superior" then
        for w in pairs(consultNameTokens(targetLow)) do wantToks[w] = true end
    end
    local isSuperiorAsk = (targetLow == "superior")
    if next(wantToks) == nil and isSuperiorAsk then
        local sup = A.CourierCorpsSuperior and A.CourierCorpsSuperior(A._corps, ctx, A._corpsOfficersAll or A._corpsOfficers)
        local supName = (type(sup) == "table" and (sup.person or sup.name)) or ctx.supname or ctx.cmdname or ctx.superior or ""
        for w in pairs(consultNameTokens(supName)) do wantToks[w] = true end
    end
    local allowAnySuperior = isSuperiorAsk and next(wantToks) == nil
    if not allowAnySuperior and next(wantToks) == nil then
        for w in pairs(consultNameTokens(text)) do wantToks[w] = true end
    end
    if not allowAnySuperior and next(wantToks) == nil then return false end
    local matched = false
    for _, c in ipairs(cands) do
        local from = c.t:match("^Radio consultation reply from ([^:]+):")
        if from and from ~= "" then
            local personOk = allowAnySuperior
            if not personOk then
                local fromToks = consultNameTokens(from)
                for w in pairs(wantToks) do
                    if fromToks[w] then personOk = true; break end
                end
            end
            if personOk and A.CourierConsultMatchesQuestion(c, askedQ, ctx) then
                matched = true
                break
            end
        end
    end
    if not matched then return false end
    local rlow = reply:lower():gsub("\226\128\153", "'")
    for _, cue in ipairs(CONSULT_ACTIVE_SEND_CUES) do
        if rlow:find(cue, 1, true) then return false end
    end
    local claimsCompleted = false
    for _, cue in ipairs(CONSULT_COMPLETED_SEND_CUES) do
        if rlow:find(cue, 1, true) then claimsCompleted = true; break end
    end
    if not claimsCompleted then return true end
    for _, cue in ipairs(CONSULT_ANSWER_REF_CUES) do
        if rlow:find(cue, 1, true) then return true end
    end
    return false
end

local function onConsultReturn(_, param)
    local prefix, body = tostring(param or ""):match("^(.-)|body=(.*)$")
    if not prefix or body == "" or not A.OfficerCallOffer then return end
    local q = A.CourierParse(prefix)
    if not q.id or not q.sender then return end
    local sender = q.sender:gsub("%%(%x%x)", function(code)
        if code == "25" then return "%" end
        if code == "7C" then return "|" end
    end)
    A.OfficerCallOffer({consult = q.id, seed = q.seed, cmdid = q.cmdid, who = sender, text = body})
end

if RegisterEvent then
    RegisterEvent("AIChat.order_outcome", onQuestionOutcome)
    RegisterEvent("AIChat.courier_ctx", onDeliver)
    RegisterEvent("AIChat.courier_event", onEvent)
    RegisterEvent("AIChat.courier_consult_ctx", onConsult)
    RegisterEvent("AIChat.courier_consult_remember", onConsultRemember)
    RegisterEvent("AIChat.courier_consult_return", onConsultReturn)
end
log("aic_courier.lua loaded")
