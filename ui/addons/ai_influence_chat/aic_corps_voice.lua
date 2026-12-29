-- aic_corps_voice.lua - #877 the CORPS board's voices (the concept canvas: the officer file opens on a line in his own voice;
-- each command flies a motto its commander chose; the memorial carries what a comrade says of the fallen).
--
-- The LLM decides the words; code gives it the facts and keeps the result. Each is a background call, asked only when the
-- board shows it, cached where it belongs, and never repeated without cause:
--   his line     once per officer per game day, kept on his card (boardLine) - asked when his file is open
--   a motto      once per command and commander, kept in the corps store (st.motto) - asked when his colours are shown
--   the eulogy   once per fallen officer, by a comrade with a real tie (mentor, protege, shipmate, successor, else the senior
--                officer), kept in the corps store (st.eulogy) - asked when the memorial is open
-- A failed or unusable reply leaves the board as it was (nothing drawn); it is logged, and asked again only after a pause.
-- Design for the floor: plain-text replies, one sentence, parsed defensively; the facts are never the model's to invent.

local A = rawget(_G, "AI_Influence") or {}
AI_Influence = A

local function log(m) if DebugError then DebugError("[AICHAT][VOICE] " .. tostring(m)) end end
local function now()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end
local function day() return (A.GameDay and A.GameDay()) or 0 end

A._corpsVoice = A._corpsVoice or { line = {}, busy = false, last = -1000, fail = {} }
local V = A._corpsVoice
local PAUSE, RETRY = 8, 120   -- seconds between any two asks; after a failed one, before asking that thing again

-- pure: one usable line from a reply - the first sentence-bearing line, quotes and stage directions gone, bounded
function A.CorpsVoiceClean(reply, maxLen)
    local t = tostring(reply or "")
    t = t:gsub("\r", "")
    local line
    for l in (t .. "\n"):gmatch("([^\n]*)\n") do
        l = l:gsub("^%s+", ""):gsub("%s+$", "")
        if l ~= "" then line = l; break end
    end
    if not line then return nil end
    -- ASCII only on screen (Zekton): typographic quotes and dashes become plain ones (first, so the quote strip sees them)
    line = line:gsub("\226\128[\152\153]", "'"):gsub("\226\128[\156\157]", '"'):gsub("\226\128[\147\148]", "-"):gsub("[\128-\255]", "")
    line = line:gsub("%b**", ""):gsub("%b[]", ""):gsub("^%s*[%w%s'%.]-:%s+", function(p) return (#p < 30) and "" or p end)
    line = line:gsub('^["\']+', ""):gsub('["\']+$', ""):gsub("^%s+", ""):gsub("%s+$", "")
    local low = line:lower()
    if line == "" or low:find("as an ai", 1, true) or low:find("language model", 1, true) or low:find("i cannot", 1, true) then return nil end
    maxLen = maxLen or 200
    if #line > maxLen then
        local cut = line:sub(1, maxLen)
        local stop = cut:match("^(.*[%.!%?])")
        line = stop or (cut:gsub("%s+%S*$", "") .. "...")
    end
    return line
end

-- pure: the facts of his command, for his own voice (the same facts the board shows)
function A.CorpsVoicePrompt(o, f, card)
    local who = tostring(f and f.rankLine or "an officer"):lower()
    local status = f and f.status and f.status.text or "unknown"
    local force = (o and o.force and o.force.total and o.force.total > 0)
        and (o.force.total .. " ships under you (S" .. o.force.s .. " M" .. o.force.m .. " L" .. o.force.l .. " XL" .. o.force.xl .. ")") or "no ships under you but your own"
    local rec = ""
    for _, r in ipairs(f and f.record or {}) do rec = rec .. r.k:lower() .. " " .. r.v .. "; " end
    local bonds = {}
    for _, b in ipairs(f and f.bonds or {}) do bonds[#bonds + 1] = b.t:lower() .. " " .. b.who end
    local temper = (A.CommandTemperament and card) and A.CommandTemperament(card) or ""
    return "You are " .. tostring(o and o.name or "an officer") .. ", " .. who .. ", an officer of the Admiral's fleet in the X4 galaxy."
        .. (card and card.persona and (" Manner: " .. tostring(card.persona) .. ".") or "")
        .. temper
        .. " FACTS (do not add others): your ship, the " .. tostring(o and o.ship or "?") .. "; right now: " .. status .. "; " .. force .. "; "
        .. "your ship's record: " .. rec
        .. ((#bonds > 0) and ("your people: " .. table.concat(bonds, ", ") .. "; ") or "")
        .. ((f and f.tour) and (f.tour:lower() .. "; ") or "")
        .. ((f and #(f.watch or {}) > 0) and ("on the security file: " .. table.concat(f.watch, " ") .. "; ") or "")
        .. "TASK: say ONE sentence, at most 28 words, to your Admiral about your command as it stands - in your own voice and temper,"
        .. " plain words. No greeting, no sign-off, no quotation marks, no stage directions, no new facts."
end

-- pure: a motto for a command's colours, chosen by its commander
function A.CorpsMottoPrompt(o, scope, card)
    return "You are " .. tostring(o and o.name or "an officer") .. ", commanding " .. tostring(scope) .. " of the Admiral's fleet in the X4 galaxy."
        .. (card and card.persona and (" Manner: " .. tostring(card.persona) .. ".") or "")
        .. ((A.CommandTemperament and card) and A.CommandTemperament(card) or "")
        .. " Your ship: the " .. tostring(o and o.ship or "?") .. "."
        .. " TASK: choose the motto your command flies on its colours - two to six words, in your own spirit."
        .. " Reply with the motto only: no quotation marks, no explanation."
end

-- pure: who speaks for a fallen officer, from real ties only -> token, kind (protege | mentor | shipmate | successor | senior) | nil
-- (a rival is never asked to speak at a memorial)
A.CORPS_EULOGY_BY = { protege = "their protege", mentor = "their mentor", shipmate = "a shipmate", successor = "who took their command",
                      senior = "senior officer of the corps" }
A.CORPS_EULOGY_ON = true   -- SETTINGS (aic_tune.lua): OFF = nobody is asked to speak; words already spoken stay on the memorial
local EULOGY_TIE = { protege = "the protege of", mentor = "the mentor of", shipmate = "a shipmate of", successor = "the officer who took the command of",
                     senior = "the senior officer of the corps, speaking for the fleet about" }   -- 586: was "...of the corps that <name>."
function A.CorpsEulogist(st, fallen, officers, bonds)
    local alive = {}
    for _, o in ipairs(officers or {}) do alive[o.token] = o end
    local tok = fallen and fallen.token
    for _, b in ipairs(bonds or {}) do
        if tok and (b.a == tok or b.b == tok) and b.kind ~= "rivalry" then
            local other = (b.a == tok) and b.b or b.a
            if alive[other] then
                -- a mentor bond is a = mentor, b = protege: if the fallen was the mentor, the speaker is the protege
                return other, (b.kind == "mentor") and ((b.a == tok) and "protege" or "mentor") or "shipmate"
            end
        end
    end
    -- the officer who took the seat (the succession on the day of the loss)
    for _, e in ipairs(type(st) == "table" and st.log or {}) do
        if tonumber(e.d) == tonumber(fallen and fallen.d) and tostring(e.what or ""):find("(succession)", 1, true) then
            for t, o in pairs(alive) do if o.name == e.who then return t, "successor" end end
        end
    end
    -- else the senior officer holding a seat
    local best, bestN
    for _, o in ipairs(officers or {}) do
        local n = (A.RankN and A.CorpsRankOf) and A.RankN(A.CorpsRankOf(o, A._rankRegistry)) or 0
        if (type(st) == "table" and st.by and st.by[o.token]) and (not bestN or n > bestN) then best, bestN = o.token, n end
    end
    if best then return best, "senior" end
    return nil
end
-- pure (586): what the record holds of the fallen, for the one who speaks. rec = the honours record (since, awards) or nil;
-- rank = the rank title or nil. Nothing the record does not hold is written.
function A.CorpsEulogyFacts(fallen, rec, rank)
    fallen = type(fallen) == "table" and fallen or {}
    local name, ship = tostring(fallen.name or "a fellow officer"), tostring(fallen.ship or "")
    local with = (ship == "" or ship == "ship" or ship == "a lost ship" or ship == "a ship of ours") and "a ship of ours" or ("the ship " .. ship)
    local out = name .. ((rank and rank ~= "") and (", " .. tostring(rank) .. ",") or "") .. " was lost with " .. with
        .. ((fallen.sector and fallen.sector ~= "") and (" in the sector " .. tostring(fallen.sector)) or "") .. " on day " .. tostring(fallen.d) .. "."
    local since = type(rec) == "table" and tonumber(rec.since) or nil
    local served = since and math.floor((tonumber(fallen.d) or 0) - since) or 0
    if served >= 1 then out = out .. " On the fleet's record for " .. served .. " day" .. ((served == 1) and "" or "s") .. "." end
    local held = {}
    for _, r in ipairs((type(rec) == "table" and A.HonoursRack) and A.HonoursRack(rec) or {}) do
        if r.kind ~= "insignia" and #held < 3 then held[#held + 1] = (tostring(r.text):gsub("%s%s+", " ")) end
    end
    if #held > 0 then out = out .. " Decorations held: " .. table.concat(held, "; ") .. "." end
    return out
end
-- CLAUDE (Codex paused) 585-586 (live 584: "a steadfast commander ... countless missions" of people the Admiral never served
-- with; live 585: "I remember ..." because the TASK still asked for a memory): the speaker is given the record; the senior
-- officer, who did not serve beside the fallen, gives the fleet's farewell from it and claims no memory
function A.CorpsEulogyPrompt(speaker, kind, fallen, rec, rank)
    return "You are " .. tostring(speaker and speaker.name or "an officer") .. ", an officer of the Admiral's fleet in the X4 galaxy - "
        .. tostring(EULOGY_TIE[kind] or "a comrade of") .. " " .. tostring(fallen.name or "a fellow officer") .. "."
        .. " THE RECORD (the only facts you may state): " .. A.CorpsEulogyFacts(fallen, rec, rank)
        .. ((kind == "senior")
            and (" You did not serve beside them. TASK: give the fleet's farewell for the memorial - one or two sentences, at most 40 words,"
                .. " in your own voice. Speak of the loss and of what the record holds. Do not say you remember them, and give them no"
                .. " qualities the record does not show.")
            or (" TASK: say what you remember of them, for the fleet's memorial - one or two sentences, at most 40 words, in your own voice."
                .. " What you felt for them is yours to say; any fact you state comes from the record."))
        .. " No quotation marks, no stage directions, no new facts about the battle."
end

-- ---------------------------------------------------------------- live: one background call at a time, paced
-- maxTokens is the model's budget, maxLen the line's length on screen: the floor model (GPT-OSS-120B) REASONS before it
-- answers, so a small budget returns an empty completion (live 2026-10-26: a 24-token motto ask came back empty)
local function ask(key, prompt, maxTokens, maxLen, onText)
    if V.busy or not A.SendDirect then return false end
    if now() - V.last < PAUSE then return false end
    if V.fail[key] and now() - V.fail[key] < RETRY then return false end
    local ticket=A.LlmAllow and A.LlmAllow("colour",{what=key,max_tokens=maxTokens or 300}) or {}
    if ticket.held then
        if A.HealthNote then A.HealthNote("social","corpsvoice","budget held") end
        return false
    end
    V.busy, V.last = true, now()
    local ok = pcall(A.SendDirect, { { role = "system", content = prompt } }, { bg = true, max_tokens = maxTokens or 300, cat = "colour",ticket=ticket }, function(okR, reply, _, errText)
        V.busy = false
        -- #906 S1 refused: no line this draw, and no failure stamped (he was never asked)
        if A.LlmHeld and A.LlmHeld(errText) then log("held for " .. key .. " (" .. tostring(errText) .. ") - no line this draw") return end
        local text = okR and A.CorpsVoiceClean(reply, maxLen or 200) or nil
        if not text then
            V.fail[key] = now()
            log("no usable reply for " .. key .. ": " .. tostring(okR and reply or errText):sub(1, 140))
            return
        end
        pcall(onText, text)
        if AIC_Hub_Menu and AIC_Hub_Menu.refresh and AIC_Hub_Menu.tab == "CORPS" then pcall(AIC_Hub_Menu.refresh) end
    end)
    if not ok then V.busy = false;if A.LlmRelease then A.LlmRelease(ticket) end end
    return ok
end

-- the officer file's line: today's, or the last one he gave (while today's is asked)
function A.CorpsVoiceLine(token, o, f, card)
    if not token then return nil end
    local d = day()
    local mem = V.line[token]
    if not mem and type(card) == "table" and type(card.boardLine) == "table" then mem = card.boardLine; V.line[token] = mem end
    -- card: his card (false when he has none yet), nil while it is still being read - his temper goes into the prompt, so wait
    if (not mem or tonumber(mem.d) ~= d) and o and card ~= nil then
        ask("line|" .. token, A.CorpsVoicePrompt(o, f, type(card) == "table" and card or nil), 300, 200, function(text)
            V.line[token] = { d = d, t = text }
            if A.WithCard then A.WithCard(token, function(c) c.boardLine = { d = d, t = text } end) end
            log("LINE " .. tostring(o.name) .. ": " .. text)
        end)
    end
    return mem and mem.t or nil
end

-- a command's motto: the one its commander chose (a new commander chooses again)
function A.CorpsMotto(billet, occ)
    local st = A._corps
    if type(st) ~= "table" or not occ then return nil end
    st.motto = type(st.motto) == "table" and st.motto or {}
    local m = st.motto[billet]
    if m and m.tk == occ.t then return m.t end
    local o
    for _, x in ipairs(A._corpsOfficers or {}) do if x.token == occ.t then o = x end end
    if o then
        local scope = A.CorpsLayout().byId[billet] and A.CorpsLayout().byId[billet].scope or billet
        local cd = (A._corpsUI and A._corpsUI.cards) and A._corpsUI.cards[occ.t] or nil
        ask("motto|" .. billet .. "|" .. occ.t, A.CorpsMottoPrompt(o, scope, type(cd) == "table" and cd or nil), 160, 60, function(text)
            text = text:gsub("[%.!]+$", "")
            if #text > 48 then return end
            st.motto[billet] = { t = text, tk = occ.t, d = day() }
            if A.CorpsSave then A.CorpsSave() end
            log("MOTTO " .. tostring(scope) .. " (" .. tostring(o.name) .. "): " .. text)
        end)
    end
    return (m and m.t and m.tk == occ.t) and m.t or nil
end

-- pure (585, live 584: "Meera Bekden" for Meera Bekker): the words give the fallen their own name, or the first name alone -
-- never the first name with another surname
function A.CorpsEulogyOk(text, fallen)
    local name = tostring(type(fallen) == "table" and fallen.name or "")
    local first = name:match("^(%S+)")
    local sur = first and name:sub(#first + 2):match("^(%S+)") or nil
    if not first or #first < 3 or not sur then return true end
    local t = tostring(text or "")
    local at = 1
    while true do
        local a, b = t:find(first, at, true)
        if not a then return true end
        local nextw = t:sub(b + 1):match("^%s+(%u[%a'%-]+)")
        if nextw then nextw = nextw:gsub("'s$", "") end   -- "Meera Bekker's watch" is her own name
        if nextw and nextw ~= sur then return false end
        at = b + 1
    end
end
-- the memorial's words for one of the fallen
function A.CorpsEulogy(fallen)
    local st = A._corps
    if type(st) ~= "table" or type(fallen) ~= "table" then return nil end
    if fallen.crew then return nil end   -- 585: crew found by a search have no record to speak from - no call, no invented praise
    if fallen.token and A.CorpsOutsideNavy and A.CorpsOutsideNavy(tostring(fallen.token)) then return nil end   -- CIVIL-CREW-2: no navy eulogy for civilian crew (the loss itself is still on file)
    st.eulogy = type(st.eulogy) == "table" and st.eulogy or {}
    local key = tostring(fallen.token or ("name:" .. tostring(fallen.name)))
    local e = st.eulogy[key]
    -- 586: words the senior officer gave before the record was shown to him (no version mark) are asked again once; with
    -- eulogies OFF they stay as they are ("words already spoken stay on the memorial")
    local by = tostring(type(e) == "table" and e.by or "")
    local stale = e and not e.v and A.CORPS_EULOGY_ON ~= false and by:sub(-#A.CORPS_EULOGY_BY.senior) == A.CORPS_EULOGY_BY.senior
    if e and not stale then return e end
    if A.CORPS_EULOGY_ON == false then return nil end
    local officers = A._corpsOfficers or {}
    local spk, kind = A.CorpsEulogist(st, fallen, officers, A.CorpsBonds and A.CorpsBonds(st, officers, A._mentor, day()) or {})
    if spk then
        local o
        for _, x in ipairs(officers) do if x.token == spk then o = x end end
        if o then
            local rec = (fallen.token and type(A._honours) == "table") and A._honours[fallen.token] or nil
            local reg = (fallen.token and type(A._rankRegistry) == "table") and A._rankRegistry[fallen.token] or nil
            local rk = (type(reg) == "table" and reg.r) or (type(rec) == "table" and type(rec.promos) == "table" and rec.promos[1] and rec.promos[1].to) or nil
            local rank = (rk and A.CorpsTitle) and A.CorpsTitle(rk) or nil
            ask("eulogy|" .. key, A.CorpsEulogyPrompt(o, kind, fallen, rec, rank), 360, 260, function(text)
                if A.CorpsEulogyOk and not A.CorpsEulogyOk(text, fallen) then   -- 585: refused; 586: asked again after the retry pause
                    log("EULOGY refused for " .. tostring(fallen.name) .. " - the words give another name: " .. tostring(text):sub(1, 120))
                    V.fail["eulogy|" .. key] = now()
                    return
                end
                local title = (A.CorpsTitle and A.CorpsRankOf) and A.CorpsTitle(A.CorpsRankOf(o, A._rankRegistry)) or ""
                st.eulogy[key] = { text = text, by = (title ~= "" and (title .. " ") or "") .. tostring(o.name) .. ", " .. A.CORPS_EULOGY_BY[kind], tk = spk, d = day(), v = 2 }
                if A.CorpsSave then A.CorpsSave() end
                log("EULOGY " .. tostring(fallen.name) .. " by " .. tostring(o.name) .. ": " .. text)
            end)
        end
    end
    return nil
end

log("aic_corps_voice.lua loaded")
