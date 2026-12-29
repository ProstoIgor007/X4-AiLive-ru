-- aic_setup_ui.lua - SETUP-1 the first-run SETUP guide (canvas Setup, WINDOW mode; Ken DEC-103 2026-11-04; trigger answered
-- 2026-11-05 SETUP-TRIGGER: the FIRST time the player opens the hub on a save - never a window popping up by itself).
-- What makes the galaxy think well, each with OPEN / LATER, as the canvas draws it:
--   THE CONNECTION                 the service's state (the hub bar's own reading)      OPEN -> SETTINGS
--   HOW MUCH THE GALAXY THINKS     the thinking budget's setting                       OPEN -> SETTINGS
--   HOUSE RULES                    how many rules are on (THE WORLD)                   OPEN -> THE WORLD
--   THE KEYS                       the four keys                                       OPEN -> SETTINGS
-- YOUR COMMANDER and THE GALAXY are on the canvas but have no store yet: not drawn until THE WORLD's pages exist.
-- Once per save: card "aic_setup" { seen = true }. SETTINGS OTHER > INTERFACE "Setup guide" WINDOW* / FIRST OFFICER'S BRIEFING
-- (302: your second-in-command asks it, the canvas's BRIEFING mode) / NEVER; THE WORLD tab
-- reopens it. Two tables of its own: with the hub's two, four - under the engine's 21. ASCII only.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][SETUP] " .. tostring(m)) end end

A.SETUP = A.SETUP or { mode = 1 }   -- 1 WINDOW (the guide, once per save), 2 NEVER, 3 FIRST OFFICER'S BRIEFING (302)
if A.SETUP.mode == nil then A.SETUP.mode = 1 end
A._setup = A._setup or { read = false, seen = false, later = {} }
local TOKEN = "aic_setup"

-- pure: should this hub opening show the guide? Only when the setting says WINDOW, the save's card has been read (never on a
-- guess) and the guide was not shown on this save yet.
function A.SetupWanted(state, mode)
    state = state or A._setup
    local m = tonumber(mode or (A.SETUP and A.SETUP.mode))
    return (m == 1 or m == 3) and state.read == true and state.seen ~= true   -- 302: the briefing is wanted the same way
end
function A.SetupMarkSeen()
    A._setup.seen = true
    if A.StoreCard then A.StoreCard(TOKEN, { seen = true }) end
    log("SETUP guide shown - it will not open by itself again on this save")
end
-- read once at UI load
if A.LoadCard then
    pcall(A.LoadCard, TOKEN, function(card)
        A._setup.read = true
        A._setup.seen = (type(card) == "table" and card.seen == true)
        if A._setup.seen then A._welcome = A._welcome or {}; A._welcome.done = true end   -- ONBOARD-2: a save that had it opens the list
        log("SETUP read: " .. (A._setup.seen and "already shown on this save" or "not shown yet on this save"))
    end)
end

-- CLAUDE QOL-SETTINGS-1 slice 2 (Ken 2026-11-21 approved; players said they did not know the military side could be eased):
-- how military the fleet is, read from the STARTER PRESETS' own six rows (aic_settings_board.lua, read at call time). get(key)
-- -> the row's value now (aic_tune TuneGet); base(key) -> its built value (TuneBase). A preset's name when every row matches it,
-- YOUR OWN MIX otherwise, nil when a row cannot be read (no guess).
local function sameVal(a, b)
    if a == b then return true end
    local x, y = tonumber(a), tonumber(b)
    if x ~= nil and y ~= nil then return x == y end
    if type(a) == "boolean" or type(b) == "boolean" then return (a == true or a == 1) == (b == true or b == 1) end
    return false
end
function A.SetupMilitary(get, base)
    if type(get) ~= "function" or not (A.SETB and A.SETB.PRESETS and A.SETB.PRESET_KEYS and A.SetBoardPresetPlan) then return nil end
    local now = {}
    for _, k in ipairs(A.SETB.PRESET_KEYS) do
        local ok, v = pcall(get, k)
        if not ok or v == nil then return nil end
        now[k] = v
    end
    for _, p in ipairs(A.SETB.PRESETS) do
        local plan = A.SetBoardPresetPlan(p.id, base)
        if type(plan) == "table" and #plan == #A.SETB.PRESET_KEYS then
            local all = true
            for _, e in ipairs(plan) do if not sameVal(now[e.key], e.value) then all = false break end end
            if all then return p.label end
        end
    end
    return "YOUR OWN MIX"
end

-- pure: the guide's rows from what the owners hold. svc = the hub bar's service { text, col } or nil; think = the thinking
-- setting's label or nil; rules = how many house rules are on; keys = the hub key's text; mil = A.SetupMilitary's label (nil:
-- no row)
function A.SetupItems(svc, think, rules, keys, world, mil)
    local out = {}
    out[#out + 1] = { k = "conn", name = "THE CONNECTION", state = (svc and svc.text) or "SEE SETTINGS", ok = (svc and svc.col == "ok") or false,
        why = "Every character thinks through the service you choose: the Player2 app on this PC, OpenRouter, or a server of your own. Nothing in AiLive works without one.",   -- live 795: it said Player2 while OpenRouter was in use
        where = "SETTINGS > OTHER > CONNECTION", tab = "SETTINGS" }
    out[#out + 1] = { k = "think", name = "HOW MUCH THE GALAXY THINKS", state = think or "STANDARD", ok = true,
        why = "Councils, rivals and the news spend calls each hour. Your own conversations are never held back by it.",
        where = "SETTINGS > OTHER > THINKING", tab = "SETTINGS" }
    if type(mil) == "string" and mil ~= "" then
        out[#out + 1] = { k = "military", name = "HOW MILITARY THE FLEET IS", state = mil, ok = true,
            why = "SIMPLE: every pilot an officer, promotion on merit, reports by message, no questions or objections. FULL MILITARY:"
                .. " enlisted small-craft pilots, career requirements, officers call you up the chain, ask by skill, object and review."
                .. " One press sets all six rows; each can still be changed alone.",
            where = "SETTINGS > STARTER PRESETS", tab = "SETTINGS" }
    end
    if type(world) == "table" then   -- 289: THE WORLD's pages with a store behind them (DEC-103 order: your commander, the world)
        local nc = tonumber(world.cmdr) or 0
        out[#out + 1] = { k = "cmdr", name = "YOUR COMMANDER", state = (nc > 0) and (nc .. ((nc == 1) and " LINE" or " LINES")) or "NOT WRITTEN", ok = nc > 0,
            why = "Who you are - where you come from, what you did before. People know it only as far as word of you has travelled.",
            where = "THE WORLD > YOUR COMMANDER", tab = "WORLD", page = "YOUR COMMANDER" }
        local gm = tonumber(world.galaxy) or 1
        out[#out + 1] = { k = "galaxy", name = "THE GALAXY", state = ({ "WRITTEN DEFAULT", "YOURS", "OFF" })[gm] or "WRITTEN DEFAULT", ok = true,
            why = "What every character knows of the world before anyone speaks. A written default ships; make it yours, or generate one from a line.",
            where = "THE WORLD > THE GALAXY", tab = "WORLD", page = "THE GALAXY" }
    end
    local n = tonumber(rules) or 0
    out[#out + 1] = { k = "rules", name = "HOUSE RULES", state = (n > 0) and (n .. ((n == 1) and " RULE" or " RULES")) or "NONE", ok = n > 0,
        why = "Your own rules for how the galaxy tells its story, such as \"Teladi never miss a mention of profit\".",
        where = "THE WORLD > HOUSE RULES", tab = "WORLD", page = "HOUSE RULES" }
    out[#out + 1] = { k = "keys", name = "THE KEYS", state = keys or "CTRL+SHIFT+U HUB", ok = true,
        why = "CTRL+SHIFT+U the hub - CTRL+SHIFT+B hail your target or answer a call - CTRL+SHIFT+J the battle tracker - CTRL+SHIFT+K send a caller away.",
        where = "SETTINGS > KEYS", tab = "SETTINGS" }
    return out
end

local C = {
    panel = { r = 7, g = 17, b = 29, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, card = { r = 10, g = 26, b = 43, a = 100 },
    sel = { r = 26, g = 122, b = 194, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 },
    soft = { r = 207, g = 230, b = 251, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 }, amber = { r = 245, g = 165, b = 36, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
    red = { r = 226, g = 96, b = 76, a = 100 }, you = { r = 15, g = 45, b = 74, a = 100 }, note = { r = 26, g = 20, b = 6, a = 100 },
    amberBtn = { r = 150, g = 100, b = 20, a = 100 },
}

-- ================================================================ 302: THE FIRST OFFICER'S BRIEFING (canvas Setup, BRIEFING mode)
-- UI-CANVAS-10 item 1 (Ken 2026-11-05). Your second-in-command - the first seated, present officer of the corps from the Admiral
-- down - asks five things for the log; each answer is drafted and read back; nothing is kept until you CONFIRM. Answers land on
-- THE WORLD's pages (YOUR COMMANDER, THE GALAXY, HOUSE RULES), where they can be changed later. One drafting call per answer
-- about your past, on your own lane (conv: never held behind the galaxy); the galaxy step reuses THE GALAXY's generator; a
-- house rule is your own line. No officer seated: the window instead.
A.BRIEF_STEPS = {
    { k = "cmdr", name = "YOUR COMMANDER", how = "Where you come from, what you have done. Drafted from your answers.",
      ask = "Commander, before we sail, a few things for the log. The crew will talk about where you come from either way - better they hear it from you. Where do you come from, and what did you do before this command?",
      facts = { "It is the commander's first day with you; you are their second-in-command.", "Before the fleet sails you take down a few things for the log.",
                "The crew will talk about where the commander comes from either way.", "Ask where the commander comes from and what they did before this command." },
      brief = "You are meeting the commander you will serve under, and you want their story in their own words before the crew invents one.",
      again = "Anything else for the record? If not, we move on." },
    { k = "galaxy", name = "THE GALAXY", how = "Keeps the standard picture unless you say otherwise.",
      ask = "Anything I should know about the galaxy we fly in? If not, the log keeps the standard picture.",
      facts = { "Ask whether there is anything you should know about the galaxy the fleet flies in.", "If not, the log keeps the standard picture of the galaxy." },
      brief = "You are still taking down the log on the commander's first day." },
    { k = "leaders", name = "FACTION LEADERS", how = "Drawn up on first contact, or all at once if you ask for it.",
      ask = "We learn who leads each realm when we first deal with them. Or I can have every realm's head drawn up now. Which will it be?",
      facts = { "The fleet learns who leads each realm when it first deals with that realm.", "Or you can have every realm's head drawn up now.",
                "Ask the commander which they want." },
      brief = "You are still taking down the log on the commander's first day." },
    { k = "rules", name = "HOUSE RULES", how = "Standing rules for how we tell it. Each answer becomes one line.",
      ask = "Any standing rules for how we tell it - how people talk, what they never mention? One at a time.",
      facts = { "Ask for any standing rules for how the fleet's story is told - how people talk, what they never mention.", "The rules are taken one at a time." },
      brief = "You are still taking down the log on the commander's first day.",
      again = "Another rule, or shall we move on?" },
    { k = "keys", name = "THE KEYS", how = "They name the four keys; nothing to set.",
      ask = "Last thing. CTRL+SHIFT+U opens the hub, CTRL+SHIFT+B hails your target or answers a call, CTRL+SHIFT+J the battle tracker, CTRL+SHIFT+K sends a caller away. That is the briefing, Commander.",
      facts = { "This is the last thing in the briefing.", "CTRL+SHIFT+U opens the hub.", "CTRL+SHIFT+B hails the commander's target or answers a call.",
                "CTRL+SHIFT+J opens the battle tracker.", "CTRL+SHIFT+K sends a caller away.", "After this, the briefing is over." },
      must = { "CTRL+SHIFT+U", "CTRL+SHIFT+B", "CTRL+SHIFT+J", "CTRL+SHIFT+K" },
      brief = "You are finishing the commander's first briefing." },
}
A.BRIEF_MAX_TALK = 8
A._brief = A._brief or { step = 1, talk = {}, asked = {}, done = {}, draft = nil, busy = false, input = nil, editing = false, msg = nil }

-- pure: the officer who briefs you - the first seated, present officer from the Admiral down (nil: nobody seated)
function A.SetupFirstOfficer(st)
    if type(st) ~= "table" or type(st.seat) ~= "table" or not A.CorpsLayout then return nil end
    local L, ranks = A.CorpsLayout(), A.CORPS_RANKS or {}
    for i = #ranks, 1, -1 do
        for _, b in ipairs(L.byRank[ranks[i]] or {}) do
            local o = st.seat[b.id]
            if type(o) == "table" and tostring(o.n or "") ~= "" and not (A.CorpsAbsent and A.CorpsAbsent(o)) then
                local title = (A.CorpsTitle and A.CorpsTitle(ranks[i])) or ranks[i]
                return { name = tostring(o.n), token = o.t, rank = ranks[i], title = title, acting = o.a and true or false, ship = tostring(o.s or ""),
                         post = tostring(b.role) .. ", " .. tostring(b.scope), label = string.upper(title .. " " .. tostring(o.n)) }
            end
        end
    end
    return nil
end
local function bsay(B, who, text)
    B.talk[#B.talk + 1] = { who = who, text = tostring(text or "") }
    while #B.talk > A.BRIEF_MAX_TALK do table.remove(B.talk, 1) end
end
function A.BriefStep(B) return A.BRIEF_STEPS[(B or A._brief).step] end
-- CLAUDE VOICE-ALL V3 (Ken 2026-11-07: "every templated NPC line - INCLUDING THE BRIEFING"): the officer says each line in their own
-- words, from the facts of that moment; "..." while they speak, the plain line if no voice comes within 20 s (or messages are PLAIN).
-- Before you CONFIRM, nothing they say may claim the entry is kept (303 rule, as BriefParse).
local NOT_YET = { "record", "logged", "in the log", "entered", "added to", "filed" }
local function bvoice(B, off, plain, facts, brief, opt)
    opt = opt or {}
    if not (A.Voice and A.VoiceWanted and A.VoiceWanted("briefing", A.VOICE and A.VOICE.mode)) then return bsay(B, off.label, plain) end
    local e = { who = off.label, text = "...", pending = true }
    B.talk[#B.talk + 1] = e
    while #B.talk > A.BRIEF_MAX_TALK do table.remove(B.talk, 1) end
    B.vn = (tonumber(B.vn) or 0) + 1
    A.Voice({ family = "briefing", speaker = { token = off.token, name = off.name, role = tostring(off.title) .. " (" .. tostring(off.post) .. "), the commander's second-in-command", officer = true },
        facts = facts or { plain }, brief = brief or "You are taking down the log on the commander's first day.", plain = { title = "BRIEFING", body = plain },
        must = opt.must, forbid = opt.forbid, wait = 20, key = "brief|" .. B.vn,
        deliver = function(_, body, voiced)
            e.text, e.pending = voiced and body or plain, nil
            local hub = AIC_Hub_Menu
            if hub and hub.refresh and hub.tab == "SETUP" then pcall(hub.refresh) end
        end })
end
A.BriefVoice = bvoice
-- the officer asks the step's question, once
function A.BriefOpen(B, off)
    local st = A.BriefStep(B)
    if st and not B.asked[st.k] then B.asked[st.k] = true; bvoice(B, off, st.ask, st.facts, st.brief, { must = st.must }) end
end
function A.BriefNext(B, off)
    B.draft, B.editing, B.input, B.msg, B.galaxyWait = nil, false, nil, nil, false
    if B.step < #A.BRIEF_STEPS then B.step = B.step + 1; A.BriefOpen(B, off) end
end
-- pure: the drafting prompt for an answer about your past (the floor model: two labelled lines, nothing to invent)
function A.BriefDraftPrompt(off, answer)
    return "You are " .. off.name .. ", " .. off.title .. " (" .. off.post .. ")" .. ((off.ship ~= "") and (", aboard the " .. off.ship) or "")
        .. ", second-in-command to the commander of this fleet in the X4 galaxy. It is the commander's first day with you, and you are"
        .. " taking down their record for the log.\nThe commander just said: \"" .. tostring(answer) .. "\"\n"
        .. "Answer in exactly two lines:\n"
        .. "SAY: <one or two sentences in your own voice: you have drafted it for the log and the commander should read it over;"
        .. " it is NOT in the log until they confirm, so never say it is recorded or logged - ask nothing new>\n"   -- 303 (live 302)
        .. "DRAFT: <the entry for the log, one or two sentences written the way a service record would say it, without 'I' -"
        .. " only what the commander said; add no deeds, titles, places, names or dates they did not give>"
end
local function fit(t, n)
    t = tostring(t or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #t > n then t = t:sub(1, n):match("^(.*[%.%!%?])%s") or t:sub(1, n) end
    if A.WorldRuleClean then return (A.WorldRuleClean(t)) end
    return (t ~= "") and t or nil
end
-- pure: SAY and DRAFT from the reply (labels tolerated with bold marks or other case); nil where a line is missing
function A.BriefParse(reply)
    local sayT, draftT
    for ln in (tostring(reply or "") .. "\n"):gmatch("([^\n]*)\n") do
        local k, v = ln:match("^[%s%*_#>-]*(%a+)[%*_]*%s*:[%*_]*%s*(.+)$")
        if k then
            k = k:upper()
            if k == "SAY" and not sayT then sayT = v elseif k == "DRAFT" and not draftT then draftT = v end
        end
    end
    local sy = sayT and fit(sayT, 300) or nil
    -- 303 (live 302: "your background has been recorded", "I've recorded your statement" before any CONFIRM): a line that
    -- says the entry is already kept is not used - the plain line stands in, so the words never run ahead of the log
    if sy then
        local l = sy:lower()
        if l:find("record") or l:find("logged") or l:find("in the log") or l:find("entered") or l:find("added to") or l:find("filed") then sy = nil end
    end
    return sy, draftT and fit(draftT, (A.WORLD and A.WORLD.MAX_CHARS) or 160) or nil
end
function A.BriefConfirm(B, off)
    local d, st = B.draft, A.BriefStep(B)
    if not d or not st then return false end
    local ok, why
    if d.kind == "cmdr" then ok, why = A.WorldListAdd("CMDR", d.text)
    elseif d.kind == "rule" then ok, why = A.WorldRuleAdd("CONVERSATIONS", d.text)
    elseif d.kind == "galaxy" then ok = A.WorldGalaxyApply and A.WorldGalaxyApply() end
    if not ok then B.msg = why or "not kept"; return false end
    B.draft, B.editing, B.input, B.msg = nil, false, nil, nil
    B.done[st.k] = true
    log("BRIEFING kept for the log: " .. d.kind)
    if d.kind == "galaxy" then bvoice(B, off, "In the log.", { "The commander confirmed the picture of the galaxy, and it is now in the log." }); A.BriefNext(B, off)
    else bvoice(B, off, "In the log. " .. tostring(st.again or ""), { "The commander confirmed the entry, and it is now in the log.",
        (st.k == "rules") and "Ask whether there is another rule, or whether to move on." or "Ask whether there is anything else for the record, or whether to move on." }) end
    return true
end
-- your answer (or, after CHANGE IT, your own words for the entry)
function A.BriefSend(B, off, text)
    local st = A.BriefStep(B)
    local t = A.WorldRuleClean and A.WorldRuleClean(text)
    if not st or not t then B.msg = "say something first"; return false end
    B.msg = nil
    if B.editing and B.draft and B.draft.kind ~= "galaxy" then   -- CHANGE IT: your words are the entry; nothing is drafted again
        B.draft.text, B.editing, B.input = t, false, nil
        return A.BriefConfirm(B, off)
    end
    bsay(B, "YOU", t)
    B.input = nil
    if st.k == "cmdr" then
        local ticket = (A.SendDirect and A.LlmAllow) and A.LlmAllow("conv", { what = "briefing draft", max_tokens = 220 }) or nil
        if not ticket or ticket.held then
            B.draft = { kind = "cmdr", text = t }; bvoice(B, off, "I will log it as you said it. Read it over.", { "You will put the commander's answer down exactly as they said it.",
                "It is not kept until the commander confirms it.", "Ask them to read it over." }, nil, { forbid = NOT_YET })
            return true
        end
        B.busy = true
        local ok = pcall(A.SendDirect, { { role = "system", content = A.BriefDraftPrompt(off, t) } }, { max_tokens = 220, cat = "conv", ticket = ticket },
            function(okR, reply, _, errText)
                B.busy = false
                local sy, d
                if okR then sy, d = A.BriefParse(reply) end
                B.draft = { kind = "cmdr", text = d or t }
                bsay(B, off.label, sy or "I have written it the way a service record would say it. Read it over.")
                log("BRIEFING draft " .. (d and "written" or ("kept in your own words" .. ((not okR and errText) and (" (" .. tostring(errText):sub(1, 60) .. ")") or ""))))
                local hub = AIC_Hub_Menu
                if hub and hub.refresh and hub.tab == "SETUP" then pcall(hub.refresh) end
            end)
        if not ok then B.busy = false; B.draft = { kind = "cmdr", text = t }; if A.LlmRelease then A.LlmRelease(ticket) end end
        return true
    elseif st.k == "galaxy" then
        if A.WorldGalaxyGenerate and A.WorldGalaxyGenerate(t) then B.galaxyWait = true; bvoice(B, off, "I will have the picture written up for the log. A moment.",
            { "You will have the commander's picture of the galaxy written up.", "It takes a moment.", "It is not kept until the commander confirms it." }, nil, { forbid = NOT_YET })
        else B.msg = (A._galaxyGen and A._galaxyGen.msg) or "the picture could not be written now" end
        return true
    elseif st.k == "rules" then
        B.draft = { kind = "rule", text = t }
        bvoice(B, off, "One line for the log, as you gave it. Read it over.", { "You wrote the commander's rule as one line, in their words.",
            "It is not kept until the commander confirms it.", "Ask them to read it over." }, nil, { forbid = NOT_YET })
        return true
    end
    return false
end

local function drawBriefing(frame, x, y, w, h, off)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local B = A._brief
    local function now() local ok, t = pcall(function() return GetCurRealTime and GetCurRealTime() end); return (ok and tonumber(t)) or 0 end
    local function act(fn) return function() B.clickAt = now(); local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    if not B.logged then B.logged = true; log("BRIEFING opened with " .. off.label) end
    if B.pendingSend then   -- SEND asked and no deactivation carried the text in: send now (live 276: the click comes first)
        B.pendingSend = false
        if tostring(B.input or ""):match("%S") then A.BriefSend(B, off, B.input) end
    end
    local G = A._galaxyGen
    if B.galaxyWait and G and not G.busy then
        B.galaxyWait = false
        if type(G.draft) == "table" and #G.draft > 0 then B.draft = { kind = "galaxy", rows = G.draft }; bvoice(B, off, "Here is the picture as I would log it. Read it over.",
            { "The picture of the galaxy is written up.", "It is not kept until the commander confirms it.", "Ask them to read it over." }, nil, { forbid = NOT_YET })
        else B.msg = G.msg or "no usable picture came back" end
    end
    A.BriefOpen(B, off)
    local st = A.BriefStep(B)
    local gap = SX(12)
    local rw = math.floor(w * 0.30)
    local lw = w - rw - gap
    local function line(t, cols, text, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
        return r
    end
    local function button(cell, label, on, fn, bg)
        cell:createButton({ active = on ~= false, bgColor = bg or C.sel, highlightColor = C.head }):setText(label, { halign = "center", fontsize = K.font(8) })
        cell.handlers.onClick = act(fn)
    end

    -- LEFT: the call (X4's default highlight mode: with "off" an edit box never activates, live 274)
    local t = frame:addTable(4, { tabOrder = K.nextTab(), x = x, y = y, width = lw, maxVisibleHeight = h, backgroundID = "solid", backgroundColor = C.panel })
    t:setColWidthPercent(1, 24); t:setColWidthPercent(4, 18)
    local hr = t:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(3):createText("  INCOMING - YOUR SECOND-IN-COMMAND", { color = C.value, fontsize = K.font(10) })
    hr[4]:createText("first load of this save", { color = C.soft, fontsize = K.font(7), halign = "right" })
    local nr = t:addRow(true, { bgColor = C.clear })
    nr[1]:setColSpan(4):createText(asc("  " .. off.title .. " " .. off.name .. (off.acting and " (acting)" or "")), { color = C.value, fontsize = K.font(12) })
    line(t, 4, "  Your second-in-command - " .. off.post .. ((off.ship ~= "") and (" - aboard " .. off.ship) or ""), C.soft, K.font(8))
    line(t, 4, "  They ask, draft each answer and read it back. Nothing goes into the log until you confirm it.", C.label, K.font(7))
    for _, m in ipairs(B.talk) do
        local r = t:addRow(true, { bgColor = (m.who == "YOU") and C.you or C.card })
        r[1]:createText(asc("  " .. m.who), { color = C.label, fontsize = K.font(7), wordwrap = true })
        r[2]:setColSpan(3):createText(asc(m.text), { color = C.value, fontsize = K.font(9), wordwrap = true })
    end
    if B.busy or B.galaxyWait then line(t, 4, "  ... writing it up for the log", C.amber, K.font(8)) end
    if B.draft then
        local dh = t:addRow(true, { bgColor = C.note })
        dh[1]:setColSpan(4):createText("  DRAFTED FOR THE LOG - " .. ((B.draft.kind == "cmdr") and "YOUR COMMANDER" or (B.draft.kind == "rule") and "HOUSE RULES (CONVERSATIONS)" or "THE GALAXY"),
            { color = C.amber, fontsize = K.font(8) })
        if B.draft.kind == "galaxy" then for _, rr in ipairs(B.draft.rows or {}) do line(t, 4, "  " .. tostring(rr.text), C.value, K.font(8)) end
        else line(t, 4, "  " .. tostring(B.draft.text), C.value, K.font(9)) end
        local br = t:addRow(true, { bgColor = C.clear })
        if not B.editing then button(br[1], "CONFIRM", not B.busy, function() A.BriefConfirm(B, off) end, C.amberBtn) end   -- 304
        if B.draft.kind ~= "galaxy" then
            button(br[2], B.editing and "KEEP THE DRAFT" or "CHANGE IT", true, function()
                if B.editing then B.editing, B.input = false, nil else B.editing, B.input = true, B.draft.text end
            end, C.card)
        end
        button(br[3], "SKIP THIS QUESTION", true, function() A.BriefNext(B, off) end, C.card)
    end
    if st and not B.draft then
        local cr = t:addRow(true, { bgColor = C.clear })
        if st.k == "leaders" then
            button(cr[1], "ON FIRST CONTACT", true, function() bsay(B, "YOU", "When we meet them is soon enough."); B.done.leaders = true; A.BriefNext(B, off) end)
            button(cr[2], "DRAW THEM ALL NOW", true, function()
                bsay(B, "YOU", "Draw them all up now."); B.done.leaders = true
                local ok = A.WorldLeadersAll and A.WorldLeadersAll(true)
                bsay(B, off.label, ok and "They are being drawn up - you will find them under THE WORLD > FACTION LEADERS." or "Every realm's head is already on file.")
                A.BriefNext(B, off)
            end)
        elseif st.k == "keys" then
            button(cr[4], "DONE", true, function()
                B.done.keys = true; B.finished = true
                log("BRIEFING finished")
                hub.tab = "DOSSIER"
            end)
        elseif st.k == "galaxy" then
            button(cr[1], "KEEP THE STANDARD PICTURE", not B.busy and not B.galaxyWait, function() bsay(B, "YOU", "The standard picture will do."); B.done.galaxy = true; A.BriefNext(B, off) end, C.card)
        else
            button(cr[4], "NEXT - MOVE ON", not B.busy, function() A.BriefNext(B, off) end, C.card)
        end
    end
    if st and (st.k == "cmdr" or st.k == "galaxy" or st.k == "rules") and (not B.draft or B.editing) then
        local er = t:addRow(true, { bgColor = C.clear })
        er[1]:createText(B.editing and "  THE ENTRY" or "  YOU", { color = C.label, fontsize = K.font(7) })
        local eb = er[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, maxChars = A.WORLD.MAX_CHARS, selectTextOnActivation = (B.input == nil),
            defaultText = "Answer in your own words" })
        if B.input ~= nil then eb:setText(asc(B.input), {}) end
        local boxStep = B.step
        er[2].handlers.onTextChanged = function(_, text) if text ~= nil and B.step == boxStep then B.input = text end end
        er[2].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
            if B.step ~= boxStep then return end   -- 304: the box of a step already left - its words are not the next step's
            if text ~= nil then B.input = text end
            local recent = B.clickAt and (now() - B.clickAt) < 0.75
            if conf and not recent and hub.tab == "SETUP" and tostring(B.input or ""):match("%S") then
                B.pendingSend = false; A.BriefSend(B, off, B.input); hub.refresh()
            end
        end
        er[4]:createButton({ active = not B.busy and not B.galaxyWait, bgColor = C.sel, highlightColor = C.head })
            :setText(B.editing and "SAVE" or "SEND", { halign = "center", fontsize = K.font(8) })
        er[4].handlers.onClick = function() B.clickAt = now(); B.pendingSend = true; hub.refresh() end
    end
    if B.msg then line(t, 4, "  Not kept: " .. tostring(B.msg), C.red, K.font(7)) end

    -- RIGHT: the briefing's steps, how it differs, the setting
    local rt = frame:addTable(2, { tabOrder = K.nextTab(), x = x + lw + gap, y = y, width = rw, maxVisibleHeight = h, highlightMode = "off",
        backgroundID = "solid", backgroundColor = C.panel })
    rt:setColWidthPercent(1, 20)
    local rh = rt:addRow(true, { bgColor = C.head })
    rh[1]:setColSpan(2):createText("  THE BRIEFING - " .. (B.finished and #A.BRIEF_STEPS or B.step) .. " of " .. #A.BRIEF_STEPS,   -- 303 (live 302: cut off)
        { color = C.value, fontsize = K.font(9) })
    for i, s in ipairs(A.BRIEF_STEPS) do
        local passed = (i < B.step) or B.finished
        -- 305 (live 304): a step passed by with nothing kept or chosen reads SKIPPED, never DONE
        local mark = (passed and B.done[s.k]) and "DONE" or passed and "SKIPPED" or (i == B.step) and "NOW" or "-"
        local r = rt:addRow(true, { bgColor = (i == B.step and not B.finished) and C.card or C.clear })
        r[1]:createText("  " .. mark, { color = (mark == "DONE") and C.green or (mark == "NOW") and C.amber or C.label, fontsize = K.font(7) })
        r[2]:createText(s.name, { color = C.value, fontsize = K.font(8) })
        local d = rt:addRow(true, { bgColor = C.clear })
        d[2]:createText(asc(s.how), { color = C.soft, fontsize = K.font(7), wordwrap = true })
    end
    local hd = rt:addRow(true, { bgColor = C.head })
    hd[1]:setColSpan(2):createText("  HOW IT DIFFERS FROM THE WINDOW", { color = C.soft, fontsize = K.font(8) })
    line(rt, 2, "  Your answers land on the same pages of THE WORLD, where you can change them later. It takes longer, and you set things by talking, not by picking from lists.", C.soft, K.font(7))
    line(rt, 2, "  With no officer seated in your corps yet, the guide opens as the window instead.", C.soft, K.font(7))
    line(rt, 2, "  Their questions are your own business: they never wait behind the galaxy's thinking.", C.soft, K.font(7))
    local sh = rt:addRow(true, { bgColor = C.head })
    sh[1]:setColSpan(2):createText("  ITS SETTING", { color = C.soft, fontsize = K.font(8) })
    line(rt, 2, "  Setup guide: FIRST OFFICER'S BRIEFING", C.value, K.font(8))
    line(rt, 2, "  SETTINGS > OTHER > INTERFACE. WINDOW: the list instead. NEVER: no guide.", C.label, K.font(7))
end

-- ================================================================ ONBOARD-2 THE WELCOME (Ken 2026-11-25; spec 4234618ed15b81e88940e63570b36c91)
-- WINDOW mode's first showing on a save walks the player in, one screen at a time: Welcome, your interface (what you gain and give
-- up), how much the galaxy talks (with what it costs, honestly), how deep command goes (the starter presets), your connection, Ready,
-- and for CLASSIC a tour of the tabs. Every choice writes the rows SETTINGS writes (aic_tune TuneSet); SKIP keeps today's defaults.
-- When it ends, this window is the old list (THE CONNECTION / HOW MUCH THE GALAXY THINKS / ...) for the rest of the save.
A._welcome = A._welcome or { step = 1 }
A.WELCOME_TALK = {
    { id = "QUIET", label = "QUIET", think = 1, restless = 1, hour = 30000,
      line = "Realms, governors and spymasters think now and then. The galaxy moves slowly; fewer messages reach you." },
    { id = "LIVELY", label = "LIVELY", think = 2, restless = 2, hour = 100000,
      line = "As AiLive was built: realms act several times a day and your officers report as things happen." },
    { id = "BUSTLING", label = "BUSTLING", think = 3, restless = 3, hour = 250000,
      line = "Everyone is busy: more council sittings, more plots and more news - and more thinking to pay for." },
}
A.WELCOME_TOUR = {
    { tab = "DOSSIER", what = "Every realm you know: where you stand with them, who speaks for them, and the record between you.",
      when = "Before you deal with a realm.", try = "Pick a realm and HAIL its representative." },
    { tab = "INBOX", what = "The reports and requests sent to you, the ones that need you first.",
      when = "Whenever the hub says something waits.", try = "Open the newest report." },
    { tab = "CORPS", what = "Your officer corps: the chain of command, open posts, and the Orders of the Day you decide.",
      when = "When an officer needs a post, a promotion or your word.", try = "Look at the Orders of the Day on the left." },
    { tab = "FLEET", what = "Your ships and what each one is doing, alerts first.", when = "When there is fighting.", try = "Pick a ship to see its orders." },
    { tab = "NEWS", what = "The galaxy's newspaper - every story follows something that really happened.", when = "Now and then, to see the galaxy move.",
      try = "Read the front page." },
    { tab = "INFLUENCE", what = "The councils' record: wars, peace offers, ultimatums and petitions, realm by realm.",
      when = "When a realm's mood towards you changes.", try = "See what each council last decided." },
    { tab = "POWER", what = "How you measure up against each realm: territory, stations, warships, standing.", when = "When you plan a move.",
      try = "Compare yourself with your strongest neighbour." },
    { tab = "INTEL", what = "What your agents and your counter-intelligence know - only what you could know.", when = "Before you trust anyone.",
      try = "See which secrets you hold." },
    { tab = "GOVERNMENT", what = "Your territory, its governors, and their log.", when = "Once you hold stations or sectors.",
      try = "See who governs your places." },
    { tab = "DOCTRINE", what = "Your fleet doctrine and the standing mandates your officers follow.", when = "When officers keep doing what you did not want.",
      try = "Read your doctrine's tenets." },
    { tab = "WORLD", what = "House rules for how the story is told, your commander's story, and this welcome again.", when = "When you want the galaxy told your way.",
      try = "Read the house rules." },
    { tab = "SETTINGS", what = "Every setting in the mod, with starter presets - each system can be turned off or eased.", when = "Whenever something is too much or too little.",
      try = "Search for a word you care about." },
}
-- pure: what an hour of the galaxy's thinking costs on the active service, said as an estimate. hour = the allowance in tokens; be =
-- ActiveBackend(); models = OpenRouter's read list ({ id, name, pin, pout }); turn = the typical call ({ inTok, outTok }). A price
-- that was not read is never guessed: the allowance alone is said.
function A.WelcomeCostLine(hour, be, models, turn)
    hour = tonumber(hour) or 0
    local base = "Up to " .. ((hour >= 1000) and (math.floor(hour / 1000) .. " thousand") or tostring(hour)) .. " tokens of the galaxy's thinking"
        .. " in an hour of play. Your own conversations are counted apart."
    local p = type(be) == "table" and tostring(be.provider or "") or ""
    if p == "player2" then return base .. " On Player2 it is paid from your Player2 credits." end
    if p == "ollama" or p == "koboldcpp" or p == "custom" then return base .. " On your own server it costs your PC's time, not money." end
    if p == "openrouter" then
        local m
        for _, e in ipairs(type(models) == "table" and models or {}) do if type(e) == "table" and e.id == be.model then m = e end end
        local ti, to = tonumber(turn and turn.inTok) or 0, tonumber(turn and turn.outTok) or 0
        if m and tonumber(m.pin) and tonumber(m.pout) and (ti + to) > 0 then
            local per = (m.pin * ti + m.pout * to) / (ti + to)
            local cost = hour * per
            return base .. " On OpenRouter with " .. tostring(m.name or m.id) .. " that is "   -- live 862: not "about under a cent"
                .. ((cost < 0.005) and "under a cent" or ("about " .. string.format("$%.2f", cost))) .. " an hour at most."
        end
        return base .. " OpenRouter's price for your model has not been read yet - see SETTINGS > OTHER > CONNECTION."
    end
    return base
end

local function drawWelcome(frame, x, y, w, h)
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX = Helper.scaleX
    local asc = K.ascii or function(t) return tostring(t) end
    local Wl = A._welcome
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local ww = math.min(w, SX(1180))
    local t = frame:addTable(3, { tabOrder = K.nextTab(), x = x + math.floor((w - ww) / 2), y = y, width = ww, maxVisibleHeight = h,
        highlightMode = "off", backgroundID = "solid", backgroundColor = C.panel })
    local function txt(s, col, fs)
        local r = t:addRow(true, { bgColor = C.clear })
        r[1]:setColSpan(3):createText(asc(s), { color = col or C.value, fontsize = fs or K.font(9), wordwrap = true })
    end
    local function btn(cell, label, on, fn, primary)
        cell:createButton({ active = true, bgColor = on and C.sel or (primary and C.sel or C.head), highlightColor = C.head })
            :setText(asc(label), { halign = "center", fontsize = K.font(8), color = on and C.value or nil })
        cell.handlers.onClick = act(fn)
    end
    local function finish(tab)
        Wl.done, Wl.step = true, 1
        hub.tab = tab
        log("WELCOME done -> " .. tostring(tab))
    end
    local function tune(key, v) local ok, took, why = pcall(A.TuneSet, key, v); if not (ok and took) then log("WELCOME " .. key .. " not set: " .. tostring(ok and why or took)) end end
    local simple = A.SimpleUIOn and A.SimpleUIOn()
    local steps = simple and 6 or 7
    local hr = t:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(2):createText("  WELCOME TO AILIVE", { color = C.value, fontsize = K.font(11) })
    hr[3]:createText(asc("step " .. math.min(Wl.step, steps) .. " of " .. steps), { color = C.soft, fontsize = K.font(8), halign = "right" })
    txt(" ", C.clear, K.font(4))
    local s = Wl.step
    if s == 1 then
        txt("Your officers, your rivals and their rulers think and talk for themselves. You lead them by talking to them.", C.value, K.font(11))
        txt("A few questions set the game up for you. Every answer can be changed later in SETTINGS.", C.label, K.font(9))
    elseif s == 2 then
        txt("YOUR INTERFACE", C.soft, K.font(9))
        local cards = {
            { v = 1, label = "SIMPLIFIED", gain = "You gain: one screen of what needs you, plain words, less to read.",
              lose = "You give up: the numbers and the full boards - still one press away in Classic." },
            { v = 0, label = "CLASSIC", gain = "You gain: every board, every number, every lever.", lose = "You give up: simplicity - there is a lot to learn." },
        }
        for _, c in ipairs(cards) do
            local on = (Wl.iface == c.v) or (Wl.iface == nil and ((simple and c.v == 1) or ((not simple) and c.v == 0)))   -- live 861: lit at once
            local r = t:addRow(true, { bgColor = C.card })
            btn(r[1], c.label, on, function() Wl.iface = c.v; tune("o_uiMode", c.v) end)
            r[2]:setColSpan(2):createText(asc(c.gain .. " " .. c.lose), { color = C.value, fontsize = K.font(8), wordwrap = true })
        end
    elseif s == 3 then
        txt("HOW MUCH SHOULD THE GALAXY TALK?", C.soft, K.font(9))
        local okT, cur = pcall(function() return A.TuneGet and A.TuneGet("o_think") end)
        local be = A.ActiveBackend and select(2, pcall(A.ActiveBackend)) or nil
        local models = type(A.OR_MODELS) == "table" and A.OR_MODELS.list or nil
        -- live 861: OpenRouter's price list is read only when the model picker opens; read it once here so the cost can be said
        if type(be) == "table" and be.provider == "openrouter" and not models and not Wl.askedModels and A.OpenRouterRefreshModels then
            Wl.askedModels = true
            pcall(A.OpenRouterRefreshModels)
        end
        for _, c in ipairs(A.WELCOME_TALK) do
            local on = (Wl.talk == c.id) or (Wl.talk == nil and okT and tonumber(cur) == c.think)   -- live 861: lit at once on the press
            local r = t:addRow(true, { bgColor = C.card })
            btn(r[1], c.label .. ((c.id == "LIVELY") and " *" or ""), on, function() Wl.talk = c.id; tune("o_think", c.think); tune("p_restless", c.restless) end)
            r[2]:setColSpan(2):createText(asc(c.line), { color = C.value, fontsize = K.font(8), wordwrap = true })
            local r2 = t:addRow(true, { bgColor = C.card })
            r2[2]:setColSpan(2):createText(asc(A.WelcomeCostLine(c.hour, be, models, A.OR_TURN)), { color = C.label, fontsize = K.font(7), wordwrap = true })
        end
        txt("* as AiLive was built. SETTINGS > OTHER > THINKING and POLITICAL > ESPIONAGE hold each part.", C.label, K.font(7))
    elseif s == 4 then
        txt("HOW DEEP SHOULD COMMAND GO?", C.soft, K.font(9))
        for _, p in ipairs((type(A.SETB) == "table" and A.SETB.PRESETS) or {}) do
            local r = t:addRow(true, { bgColor = C.card })
            btn(r[1], p.label .. ((p.id == "STANDARD") and " *" or ""), Wl.depth == p.id, function()
                Wl.depth = p.id
                local plan, n = (A.SetBoardPresetPlan and A.SetBoardPresetPlan(p.id, A.TuneBase)) or {}, 0
                for _, e in ipairs(plan) do local ok, took = pcall(A.TuneSet, e.key, e.value); if ok and took then n = n + 1 end end
                log("WELCOME depth " .. tostring(p.id) .. ": " .. n .. " of " .. #plan .. " rows set")
            end)
            r[2]:setColSpan(2):createText(asc(p.note), { color = C.value, fontsize = K.font(8), wordwrap = true })
        end
        txt("* as AiLive was built. SETTINGS > STARTER PRESETS sets these again at any time.", C.label, K.font(7))
    elseif s == 5 then
        txt("YOUR CONNECTION", C.soft, K.font(9))
        local bar
        pcall(function() bar = A.HubBarRead and A.HubBarRead() end)
        local svc = type(bar) == "table" and bar.service or nil
        -- live 861: the bar can only check Player2 (READY = "ok"); any other service reads "muted" - unknown, not broken - so only
        -- "bad" (not answering / account spent) or no service at all says to set one up
        local col = type(svc) == "table" and svc.col or nil
        local name = (type(svc) == "table" and svc.text) and tostring(svc.text) or nil
        txt(name or "No service chosen yet.", (col == "ok" and C.green) or ((col == "bad" or not name) and C.amber) or C.value, K.font(10))
        if col == "bad" or not name then
            txt("Characters need a service to think: the free Player2 app, your own model server, or an OpenRouter account.", C.value, K.font(9))
            local r = t:addRow(true, { bgColor = C.clear })
            btn(r[1], "OPEN SETTINGS", false, function() finish("SETTINGS") end)
        elseif col == "ok" then
            txt("Your characters can think. Nothing to do here.", C.label, K.font(9))
        else
            txt("Your characters think through this service. If they answer when you hail them, it works.", C.label, K.font(9))
        end
    elseif s == 6 then
        txt("READY", C.soft, K.font(9))
        if simple then
            txt("Start on TODAY: it shows what needs you, what happened and who to talk to.", C.value, K.font(10))
            local r = t:addRow(true, { bgColor = C.clear })
            btn(r[1], "START ON TODAY", true, function() finish("TODAY") end, true)
        else
            txt("The Classic hub has many boards. The tour shows each one in a line or two.", C.value, K.font(10))
            local r = t:addRow(true, { bgColor = C.clear })
            btn(r[1], "TAKE THE TOUR", true, function() Wl.step, Wl.tour = 7, 1 end, true)
            btn(r[2], "START", false, function() finish((A.GuideLand and A.GuideLand()) or "DOSSIER") end)
        end
        return
    elseif s == 7 then
        local list = {}
        for _, e in ipairs(A.WELCOME_TOUR) do if not hub.tabShown or hub.tabShown(e.tab) then list[#list + 1] = e end end
        local i = math.max(1, math.min(tonumber(Wl.tour) or 1, #list))
        local e = list[i]
        if e then
            txt("THE TOUR - " .. e.tab .. "  (" .. i .. " of " .. #list .. ")", C.soft, K.font(9))
            txt(e.what, C.value, K.font(10))
            txt("When to look: " .. e.when, C.label, K.font(9))
            txt("Try first: " .. e.try, C.label, K.font(9))
            local r = t:addRow(true, { bgColor = C.clear })
            btn(r[1], (i > 1) and "BACK" or "BACK TO READY", false, function() if i > 1 then Wl.tour = i - 1 else Wl.step = 6 end end)
            btn(r[2], "GO THERE", false, function() finish(e.tab) end)
            if i < #list then btn(r[3], "NEXT", true, function() Wl.tour = i + 1 end, true)
            else btn(r[3], "FINISH", true, function() finish((A.GuideLand and A.GuideLand()) or "DOSSIER") end, true) end
        end
        return
    end
    txt(" ", C.clear, K.font(4))
    local nr = t:addRow(true, { bgColor = C.clear })
    if s > 1 then btn(nr[1], "BACK", false, function() Wl.step = s - 1 end) end
    btn(nr[2], "SKIP", false, function() finish(simple and "TODAY" or ((A.GuideLand and A.GuideLand()) or "DOSSIER")) end)
    btn(nr[3], "NEXT", true, function() Wl.step = s + 1 end, true)
end
A.WelcomeDraw = drawWelcome

local function draw(frame, x, y, w, h)
    if tonumber(A.SETUP and A.SETUP.mode) == 1 and not (A._welcome and A._welcome.done) then   -- ONBOARD-2: WINDOW walks you in first
        return drawWelcome(frame, x, y, w, h)
    end
    if tonumber(A.SETUP and A.SETUP.mode) == 3 then   -- 302: the briefing, when an officer is seated to give it
        if type(A._corps) ~= "table" and A.CorpsEnsure and not A._setup.corpsAsked then
            A._setup.corpsAsked = true
            A.CorpsEnsure(function() local hb = AIC_Hub_Menu; if hb and hb.active and hb.tab == "SETUP" and hb.refresh then hb.refresh() end end)
        end
        local off = A.SetupFirstOfficer(A._corps)
        if off then return drawBriefing(frame, x, y, w, h, off) end
    end
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    local asc = K.ascii or function(t) return tostring(t) end
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local bar
    pcall(function() bar = A.HubBarRead and A.HubBarRead() end)
    local think
    pcall(function()
        local v = A.TuneGet and A.TuneGet("o_think")
        think = ({ [1] = "FRUGAL", [2] = "STANDARD", [3] = "GENEROUS", [4] = "NO LIMIT" })[tonumber(v) or 0]
    end)
    local nRules = 0
    if A._world and A._world.st and A.WorldRulesOf then
        for _, sl in ipairs(A.WORLD.SLOTS) do for _, r in ipairs(A.WorldRulesOf(A._world.st, sl)) do if r.on ~= false then nRules = nRules + 1 end end end
    end
    local world = nil
    if A._world and A._world.st and A.WorldListOf then   -- 289: the world is read - its pages join the guide
        local nc = 0
        for _, r in ipairs(A.WorldListOf(A._world.st, "CMDR")) do if r.on ~= false then nc = nc + 1 end end
        world = { cmdr = nc, galaxy = A.WORLD.galaxyMode }
    end
    local okM, mil = pcall(A.SetupMilitary, A.TuneGet, A.TuneBase)   -- QOL-SETTINGS-1 slice 2
    local items = A.SetupItems(bar and bar.service, think, nRules, nil, world, okM and mil or nil)
    local set = 0
    for _, it in ipairs(items) do if it.ok then set = set + 1 end end

    local ww = math.min(w, SX(1180))
    local wx = x + math.floor((w - ww) / 2)
    local t = frame:addTable(4, { tabOrder = K.nextTab(), x = wx, y = y, width = ww, maxVisibleHeight = h, highlightMode = "off",
        backgroundID = "solid", backgroundColor = C.panel })
    t:setColWidthPercent(2, 30); t:setColWidthPercent(3, 11); t:setColWidthPercent(4, 11)
    local hr = t:addRow(true, { bgColor = C.head })
    hr[1]:setColSpan(3):createText("  WELCOME TO AILIVE", { color = C.value, fontsize = K.font(11) })
    hr[4]:createText(asc(set .. " of " .. #items .. " set"), { color = C.soft, fontsize = K.font(8), halign = "right" })
    local s1 = t:addRow(true, { bgColor = C.clear })
    s1[1]:setColSpan(4):createText("  The people of this galaxy think for themselves. These things decide how well.", { color = C.value, fontsize = K.font(9) })
    local s2 = t:addRow(true, { bgColor = C.clear })
    s2[1]:setColSpan(4):createText("  Open any of them now, or later from the hub. This shows once on each save.", { color = C.label, fontsize = K.font(8) })
    if tonumber(A.SETUP and A.SETUP.mode) == 3 then   -- 302: the briefing was asked for, but nobody is seated to give it
        local s3 = t:addRow(true, { bgColor = C.clear })
        s3[1]:setColSpan(4):createText("  No officer is seated in your corps yet, so the guide is this list instead of their briefing.", { color = C.amber, fontsize = K.font(8) })
    end
    for _, it in ipairs(items) do
        local later = A._setup.later[it.k]
        local r = t:addRow(true, { bgColor = C.card })
        r[1]:createText(asc("  " .. it.name), { color = later and C.label or C.value, fontsize = K.font(9) })
        r[2]:createText(asc(it.state), { color = it.ok and C.green or C.amber, fontsize = K.font(8) })
        r[3]:createButton({ active = true, bgColor = C.sel, highlightColor = C.head }):setText("OPEN", { halign = "center", fontsize = K.font(8) })
        r[3].handlers.onClick = act(function()
            hub.tab = it.tab
            if it.page and A._worldUI then A._worldUI.page, A._worldUI.editing, A._worldUI.draft, A._worldUI.msg = it.page, nil, nil, nil end   -- 289
        end)
        r[4]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText(later and "LATER - OK" or "LATER", { halign = "center", fontsize = K.font(8) })
        r[4].handlers.onClick = act(function() A._setup.later[it.k] = not later end)
        local d = t:addRow(true, { bgColor = C.clear })
        d[1]:setColSpan(4):createText(asc("    " .. it.why), { color = C.soft, fontsize = K.font(8), wordwrap = true })
        local wr = t:addRow(true, { bgColor = C.clear })
        wr[1]:setColSpan(4):createText(asc("    " .. it.where), { color = C.label, fontsize = K.font(7) })
    end
    local f = t:addRow(true, { bgColor = C.clear })
    f[1]:setColSpan(3):createText("  Everything here is also in the hub: SETTINGS and THE WORLD. Nothing is required to play.", { color = C.label, fontsize = K.font(8), wordwrap = true })
    f[4]:createButton({ active = true, bgColor = C.sel, highlightColor = C.head }):setText("DONE FOR NOW", { halign = "center", fontsize = K.font(8) })
    f[4].handlers.onClick = act(function() hub.tab = (A.GuideLand and A.GuideLand()) or "DOSSIER" end)   -- 610 ONBOARD-1: on to GETTING STARTED
end

A.SetupDraw = draw
if AIC_Hub_Menu then
    AIC_Hub_Menu.extraTabs = AIC_Hub_Menu.extraTabs or {}
    AIC_Hub_Menu.extraTabs.SETUP = draw
    log("SETUP guide registered")
end
log("aic_setup_ui.lua loaded")
