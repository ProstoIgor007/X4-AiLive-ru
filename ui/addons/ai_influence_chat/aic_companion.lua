-- aic_companion.lua - SHAPE A COMPANION (SPEC-COMPANION-SHAPE-1, GitHub #265; Claude, COMPANION-1 #259)
--
-- A player asked: "How much can I configure an npc personality or relationship? Can npcs act more like friends? Family?" The mod
-- kept a minted persona, a history and memories for everyone, and gave the player no say in any of it. Here the player says, on
-- a person's file, what that person IS TO THEM (wingman, right hand, friend, family, rival), picks up to three traits and writes
-- a short note about them. That rides in the person's briefing every time they speak.
--   - The role sets TONE. Closeness is still earned: the bond tier still decides what they volunteer (aic_uix.lua BondTier).
--   - Being named is something the person would notice, so it lands once as a memory of theirs. Traits and the note do not.
--   - Unmarking removes the briefing block; their memories stay.
--   - SETTINGS: SOCIAL > CONVERSATION "Companion slots" (s_compSlots 3 / 6 / 10). Lowering it never unmarks anyone.
-- There was no table of persona traits to pick from (a persona is minted as free text, card.persona), so the list is here.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][COMPANION] " .. tostring(m)) end end
local function s(x) return (x == nil) and "" or tostring(x) end

A.COMPANION = A.COMPANION or { slots = 6 }
A.COMPANION.noteMax = 200       -- the note about them, in characters
A.COMPANION.traitMax = 3

-- what they are to the commander: the tone, said to the person ("you" is the person; the player is the commander)
A.COMPANION_ROLES = {
    { id = "wingman", name = "Wingman", a = "their wingman",
      talk = "as the pilot who flies beside them would", tone = "You fly beside the commander and they count on you there. Speak as one pilot to another: plainly, with the ease and humour of people who have each other's backs." },
    { id = "right_hand", name = "Right hand", a = "their right hand",
      talk = "as the one whose judgement they trust first would", tone = "The commander relies on your judgement before anyone else's. Speak frankly, bring them trouble early, and tell them when you think they are wrong." },
    { id = "friend", name = "Friend", a = "a friend",
      talk = "as a friend would, asking after them when you have not just done so", tone = "The commander counts you as a friend, not only as crew. Off the business of the day, talk as friends do: easily, about your own life and theirs, and ask after them." },
    { id = "family", name = "Family", a = "family",
      talk = "as family would, asking after them when you have not just done so", tone = "The commander counts you as family in all but blood. You are familiar and protective with them, and free to tease or scold them as family does." },
    { id = "rival", name = "Rival", a = "a rival they respect",
      talk = "as a rival would, with an edge and no flattery", tone = "The commander counts you as a rival they respect. Needle them, measure yourself against them, and never flatter them." },
    -- 1195 (Daniel's ask: "the depth of space opera romance ... not explicit"): love as the old stories tell it, in words
    { id = "beloved", name = "Beloved", a = "the one they love",
      talk = "as someone who loves them would, tenderly and without display", tone = "The commander and you love each other, the way the old stories tell it: devotion, longing and care, shown in words and small gestures. Speak to them warmly and personally, notice how they are, and let it show that they matter to you. Keep it to feeling and words: affectionate, never explicit." },
    -- Ken 2026-12-19 "we need different levels of a romantic relationship status": courting -> beloved -> betrothed -> spouse
    { id = "courting", name = "Courting", a = "someone they are courting",
      talk = "as someone newly courting them would, glad of it and a little careful", tone = "The commander and you have begun courting. It is new and neither of you is sure of it yet: you are glad of their company, you find reasons to linger, and you do not presume. Speak warmly and with interest in them. Keep it to feeling and words: affectionate, never explicit." },
    { id = "betrothed", name = "Betrothed", a = "their betrothed",
      talk = "as the one who has promised to marry them would, sure of them and looking ahead", tone = "The commander and you are betrothed: you have promised to marry, and the day is not yet set. You are sure of each other, you speak of the life ahead, and you notice how they are. Keep it to feeling and words: affectionate, never explicit." },
    -- Ken 2026-12-19: "espouse NPCs ... people do want this". One spouse at a time (A.CompanionSpouse); the ship knows
    { id = "spouse", name = "Spouse", a = "their husband or wife",
      talk = "as their husband or wife would, at home with them and without display", tone = "The commander and you are married. You have chosen each other and it is settled between you: you share a life, you worry when they fly into danger, you tease them as only a spouse may, and you tell them the truth when no one else will. Speak to them as the person who knows them best. Keep it to feeling and words: affectionate, never explicit." },
    -- 1227 (#275 W6, E2): it can end - said in conversation by either, or on the file. Never offered; only what is left afterwards
    { id = "former", name = "Former partner", a = "someone they were once with",
      talk = "as someone who was once with them would, civil and careful, with things left unsaid", tone = "The commander and you were together once, and it ended. You are not a couple any more and you do not speak as one: no endearments,"
          .. " no \"we\". You still know them better than most do, for good and ill." },
}
-- 1195 live: a named friend's panel read "Guarded - measuring you" (the mood of a stranger at the same trust). How a companion
-- meets the commander, for the channel's MOOD line; fear, hostility and open grievance still win (aic_menu.lua)
A.COMPANION_MOOD = { wingman = "Easy - at your wing", right_hand = "Frank - speaking plainly", friend = "At ease - glad to see you",
    family = "Fond - keeping an eye on you", rival = "Sharp - sizing you up", beloved = "Tender - glad you are here",
    spouse = "At home - glad you are back", courting = "Warm - a little shy", betrothed = "Bright - looking ahead", former = "Careful - it is over" }
A.COMPANION_TRAITS = {
    "Steady", "Bold", "Cautious", "Hot-headed", "Dry-witted", "Cheerful", "Gruff", "Gentle", "Blunt", "Thoughtful", "Playful",
    "Sardonic", "Earnest", "Loyal", "Proud", "Curious", "Stubborn", "Easygoing", "Protective", "Restless", "Devout", "Irreverent",
    "Warm", "Reserved",
}
-- 1190: the tail no longer says "no closer than what you have been through" - beside "the commander counts you as a friend" the
-- floor model took it as "stay distant". Naming is the commander's move; the deeper things stay earned (the bond gate says which)
A.COMPANION.tail = " This is how you speak with the commander from now on. What you would trust them with - a secret, a favour,"
    .. " a standing arrangement - is still earned by what you go through together."

local ROLE, TRAIT = {}, {}
for _, r in ipairs(A.COMPANION_ROLES) do ROLE[r.id] = r end
for _, t in ipairs(A.COMPANION_TRAITS) do TRAIT[t] = true end

-- pure: the role by id | nil
function A.CompanionRole(id) return ROLE[s(id)] end
-- pure: the note as it is kept - no brackets or control characters, single spaces, cut at a word within the limit
function A.CompanionNote(text)
    local t = s(text):gsub("[%[%]{}<>|]", ""):gsub("%c", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local max = A.COMPANION.noteMax
    if #t > max then
        local cut = t:sub(1, max)
        t = (cut:match("^(.*%S)%s+%S*$") or cut):gsub("[%s,;:%-]+$", "")
    end
    return t
end
-- pure: traits as kept - known words only, none twice, at most three, in the order given
function A.CompanionTraits(list)
    local out, seen = {}, {}
    for _, w in ipairs(type(list) == "table" and list or {}) do
        w = s(w)
        if TRAIT[w] and not seen[w] and #out < A.COMPANION.traitMax then out[#out + 1] = w; seen[w] = true end
    end
    return out
end

-- ---------------------------------------------------------------- the record (one small store, guarded: read before any write)
local TOKEN = "aic_companions"
A._comp = A._comp or { list = {} }

local function save()
    if not (A.StoreCard and A.NewCard) then return end
    local c = A.NewCard()
    c.v, c.cp = 1, A._comp.list
    c.rom = A._comp.rom   -- SPEC-ROMANCE-1 #274: the asks made of each person (aic_romance.lua)
    A.StoreCard(TOKEN, c)
end
function A.CompanionHydrate()
    if A._compHydrated or not A.LoadCard then return end
    A._compHydrated = true
    A.LoadCard(TOKEN, function(card, _, why)
        local n = 0
        if why ~= "timeout" then A._comp.read = true end
        -- review 1210: a talk or a fight before this read left a fresh record in memory, and the stored one was then thrown away whole.
        -- Now each person's stored record is taken, and what happened since is added to it.
        if type(card) == "table" and type(card.rom) == "table" then
            local mem = type(A._comp.rom) == "table" and A._comp.rom or {}
            for tok, old in pairs(card.rom) do
                local new = mem[tok]
                if type(new) ~= "table" or type(old) ~= "table" then
                    if new == nil then mem[tok] = old end
                else
                    -- the feeling: what was kept, moved by what happened since (new.dh), never under what goes with a role they were just given
                    local floor = A.ROMANCE and A.ROMANCE.FLOOR and A.ROMANCE.FLOOR[s(new.ro)] or 0
                    local h = old.h and math.max(0, floor, math.min(100, (tonumber(old.h) or 0) + (tonumber(new.dh) or 0))) or new.h
                    local sameDay, sameLove = old.tl ~= nil and old.tl == new.tl, old.ld ~= nil and old.ld == new.ld
                    for k, v in pairs(old) do
                        if new[k] == nil then new[k] = v
                        elseif k == "h" then new.h = h
                        elseif k == "hs" then new.hs = math.max(tonumber(v) or 0, tonumber(new.hs) or 0)
                        elseif (k == "hw" or k == "hc") and old.hd == new.hd then new[k] = (tonumber(v) or 0) + (tonumber(new[k]) or 0)
                        elseif k == "td" and new.ro == nil then new.td = (tonumber(v) or 0) + (tonumber(new.td) or 0) - (sameDay and 1 or 0)
                        elseif k == "lv" then new.lv = (tonumber(v) or 0) + (tonumber(new.lv) or 0) - (sameLove and 1 or 0)
                        elseif k == "kn" and type(v) == "table" and type(new.kn) == "table" then for t, d in pairs(v) do new.kn[t] = d end end
                    end
                end
            end
            for _, x in pairs(mem) do if type(x) == "table" then x.dh = nil end end
            A._comp.rom = mem
        end
        if type(card) == "table" and type(card.cp) == "table" then
            for tok, e in pairs(card.cp) do
                if type(e) == "table" and ROLE[s(e.r)] and A._comp.list[tok] == nil then
                    A._comp.list[tok] = { n = s(e.n), r = s(e.r), t = A.CompanionTraits(e.t), x = A.CompanionNote(e.x), d = tonumber(e.d) or 0,
                                             s = (type(e.s) == "table") and e.s or nil,   -- slice 2a: their story (aic_past.lua)
                                             p = (type(e.p) == "string") and e.p or nil, w = (type(e.w) == "string") and e.w or nil }   -- slice 2b: their people, where they serve
                    n = n + 1
                end
            end
        end
        log("record read: " .. n .. " companion(s)")
    end)
end

A.CompanionSave = save   -- slice 2a: the story is kept with the companion (aic_past.lua)
function A.CompanionGet(tok) return A._comp.list[s(tok)] end
function A.CompanionCount() local n = 0; for _ in pairs(A._comp.list) do n = n + 1 end; return n end
function A.CompanionSlots() return math.max(1, math.floor(tonumber(A.COMPANION.slots) or 6)) end
-- -> the companions, first named first: { { tok, n, r, t, x, d }, ... }
function A.CompanionList()
    local out = {}
    for tok, e in pairs(A._comp.list) do out[#out + 1] = { tok = tok, n = e.n, r = e.r, t = e.t, x = e.x, d = e.d } end
    table.sort(out, function(a, b) if a.d ~= b.d then return a.d < b.d end; return a.tok < b.tok end)
    return out
end

-- the person would notice being named: one memory of theirs, in their words (never for traits or the note)
local function remember(tok, role, how)
    if not (A.MemLand and A.AddCardFact) then return end
    local text = "The commander named me " .. role.a .. "."
    -- asked and answered in conversation (aic_romance.lua): they remember saying yes, not being named
    if how == "earned" and A.ROMANCE and A.ROMANCE.MEM then
        local said = { courting = "YES_court", beloved = "YES_together", betrothed = "YES_marry", spouse = "YES_wed" }
        text = A.ROMANCE.MEM[said[role.id] or ""] or text
    end
    if role.id == "former" then return end   -- aic_romance.lua A.RomanceEnd says how it ended
    A.MemLand(tok, function(card) if type(card) == "table" then A.AddCardFact(card, text, "game_observed", 9, "relationship") end end)
end

-- name what they are to you (marks them if they were not a companion) -> true | false, why
-- the commander's husband or wife: their token, or nil (one at a time)
function A.CompanionSpouse()
    for tok, e in pairs(A._comp.list) do if type(e) == "table" and e.r == "spouse" then return tok end end
    return nil
end
-- how = "earned": asked and answered in conversation (aic_romance.lua) - never held back by the slots or by the Romance setting
function A.CompanionSetRole(tok, id, name, how)
    tok = s(tok)
    local role = ROLE[s(id)]
    if tok == "" or not role then return false, "no such role" end
    if role.id == "spouse" then
        local have = A.CompanionSpouse()
        if have and have ~= tok then return false, "married" end
    end
    local e = A._comp.list[tok]
    -- SETTINGS "Romance": only "in conversation or on their file" lets love be chosen on the file
    if how ~= "earned" and not (e and e.r == role.id) and A.RomanceRole and A.RomanceRole(role.id)
       and A.RomanceMode and A.RomanceMode() ~= "both" then
        return false, "earned"
    end
    if not e then
        if how ~= "earned" and A.CompanionCount() >= A.CompanionSlots() then return false, "full" end
        e = { n = s(name), r = role.id, t = {}, x = "", d = (A.GameDay and tonumber(A.GameDay())) or 0 }
        A._comp.list[tok] = e
    elseif e.r == role.id then
        return true, "same"
    else
        e.r = role.id
        if s(name) ~= "" then e.n = s(name) end
    end
    log("NAMED " .. s(e.n) .. " (" .. tok .. ") " .. role.id .. " - " .. A.CompanionCount() .. " of " .. A.CompanionSlots())
    remember(tok, role, how)
    if A.RomanceNamed then A.RomanceNamed(tok, role.id) end   -- named so: they feel at least what goes with it (aic_romance.lua)
    save()
    return true, "named"
end
function A.CompanionUnmark(tok)
    tok = s(tok)
    if not A._comp.list[tok] then return false end
    log("UNMARKED " .. s(A._comp.list[tok].n) .. " (" .. tok .. ")")
    A._comp.list[tok] = nil
    save()
    return true
end
-- trait in slot 1..3; nil or an unknown word empties the slot
function A.CompanionSetTrait(tok, slot, word)
    local e = A._comp.list[s(tok)]
    slot = math.floor(tonumber(slot) or 0)
    if not e or slot < 1 or slot > A.COMPANION.traitMax then return false end
    local cur = {}
    for i = 1, A.COMPANION.traitMax do cur[i] = e.t[i] or false end
    cur[slot] = TRAIT[s(word)] and s(word) or false
    local flat = {}
    for i = 1, A.COMPANION.traitMax do if cur[i] then flat[#flat + 1] = cur[i] end end
    e.t = A.CompanionTraits(flat)
    save()
    return true
end
function A.CompanionSetNote(tok, text)
    local e = A._comp.list[s(tok)]
    if not e then return false end
    e.x = A.CompanionNote(text)
    save()
    return true
end

-- ---------------------------------------------------------------- the briefing (provider char.companion, section B)
local function words(list)
    local w = {}
    for _, t in ipairs(list or {}) do w[#w + 1] = s(t):lower() end
    if #w == 0 then return nil end
    if #w == 1 then return w[1] end
    return table.concat(w, ", ", 1, #w - 1) .. " and " .. w[#w]
end
function A.CompanionBlock(e)
    local role = type(e) == "table" and ROLE[s(e.r)] or nil
    if not role then return nil end
    local out = " WHAT YOU ARE TO THE COMMANDER - " .. role.tone
    local tw = words(e.t)
    if tw then out = out .. " By nature you are " .. tw .. ": that is who you are, and where an older description of you differs, this one holds." end
    -- replay 1188: "What the commander knows of you: Has a sister ... he worries about" was read as the COMMANDER's sister. The note
    -- is the player's free text about this person, so it is quoted and said to be about them
    if s(e.x) ~= "" then
        out = out .. " The commander's note about you" .. (s(e.n) ~= "" and (", " .. s(e.n)) or "")
            .. " (every word of it describes you, not the commander): \"" .. s(e.x):gsub('"', "'") .. "\"."
    end
    -- slice 2a (#265): the past the commander wrote for them (aic_past.lua; nil when none is written or the setting is OFF)
    local story = A.PastBlock and A.PastBlock(e) or nil
    if story then out = out .. story end
    return out .. A.COMPANION.tail
end
function A.CompanionPromptFor(T)
    if type(T) ~= "table" then return nil end
    return A.CompanionBlock(A._comp.list[s(T.token)])
end
-- the cue that rides right after the commander's words. Live 1188 (Meli Noore, named a friend): with the block in a 37,000-character
-- briefing and two thousand characters of ship readings on the line, "anything on your mind tonight?" was still answered with a
-- ship report. Replayed on that turn, this cue after the words turned the answer personal and left a ship question answered truly
function A.CompanionLine(e)
    local role = type(e) == "table" and A.CompanionRole(e.r) or nil
    if not role then return nil end
    -- live 1189: on "what is your ship doing?" she answered truly, then told the same childhood story again and asked after the
    -- commander a second time. Replayed: "answer that plainly and stop" and "nothing you have already said" ended both
    return " [PERSONAL TALK: you are speaking with the commander as " .. role.a .. ". If this line gives an order or asks about the"
        .. " ship, answer that plainly and stop. Otherwise answer " .. role.talk .. " - from your own life and nature, not with a"
        .. " status report. Say nothing you have already said in this conversation.]"
end
function A.CompanionLineFor(token) return A.CompanionLine(A._comp.list[s(token)]) end
-- the least the bond line may say of a named companion (live 1188: the save's 186 people were all "a stranger", so a named friend
-- was also told "stay transactional and volunteer nothing personal"). 2 = a friendly contact; a rival is 1, an acquaintance.
-- The bond itself is not touched: confidant, deeply bonded and pacts are still earned
-- live: the MOOD line for the person on the channel, when they are a named companion | nil
function A.CompanionMood(ctx)
    if type(ctx) ~= "table" or not A.ResolveNpcToken then return nil end
    local ok, tok = pcall(A.ResolveNpcToken, ctx)
    local e = ok and A._comp.list[s(tok)] or nil
    return e and A.COMPANION_MOOD[s(e.r)] or nil
end
function A.CompanionBondFloor(token)
    local e = A._comp.list[s(token)]
    if not (e and A.CompanionRole(e.r)) then return 0 end
    return e.r == "rival" and 1 or 2
end

-- ---------------------------------------------------------------- the file (CORPS dossier): what they are, three traits, a note
-- kit = { TOK, K, refresh, dhead } from the screen that draws the dossier table (2 columns)
function A.CompanionDossierRows(dt, tok, name, kit)
    if not (dt and kit and Helper) then return end
    local TOK, K = kit.TOK, kit.K
    local asc = (K and K.ascii) or s
    tok = s(tok)
    local e = A._comp.list[tok]
    local h = Helper.standardButtonHeight or 33
    kit.dhead(dt, "Companion", 2)
    local full = (not e) and A.CompanionCount() >= A.CompanionSlots()
    -- WHAT THEY ARE TO YOU
    local r = dt:addRow(true, {})
    r[1]:createText(full and ("All " .. A.CompanionSlots() .. " companion slots are taken") or "To you", { color = full and TOK.dim or TOK.label })
    local ro = { { id = "none", text = "Not a companion", icon = "", displayremoveoption = false } }
    local wed = A.CompanionSpouse()
    for _, x in ipairs(A.COMPANION_ROLES) do
        -- someone else is the commander's spouse already: the choice is not offered here
        -- SETTINGS "Romance": unless love may be chosen on the file, it is offered only to the one who already is
        local byAsking = A.RomanceRole and A.RomanceRole(x.id) and A.RomanceMode and A.RomanceMode() ~= "both" and not (e and e.r == x.id)
        if not (x.id == "spouse" and wed and wed ~= tok) and not byAsking and not (x.id == "former" and not (e and e.r == "former")) then ro[#ro + 1] = { id = x.id, text = asc(x.name), icon = "", displayremoveoption = false } end
    end
    r[2]:createDropDown(ro, { active = not full, height = h, startOption = e and e.r or "none" })
    r[2].handlers.onDropDownConfirmed = function(_, id)
        -- 1227 (E2): a love that was earned is not wiped off a file unnoticed - they are told it is over, and stay a former partner
        local had = A._comp.list[tok]
        if id and had and A.RomanceEndedOnFile and A.RomanceEndedOnFile(tok, name, had.r, id) then id = (id ~= "none") and id or nil end
        if id == "none" then A.CompanionUnmark(tok) elseif id then A.CompanionSetRole(tok, id, name) end
        if kit.refresh then kit.refresh() end
    end
    if not e then return end
    -- THREE TRAITS
    for i = 1, A.COMPANION.traitMax do
        local tr = dt:addRow(true, {})
        tr[1]:createText(i == 1 and "By nature" or "", { color = TOK.label })
        local to = { { id = "none", text = "-", icon = "", displayremoveoption = false } }
        for _, w in ipairs(A.COMPANION_TRAITS) do
            local taken = false
            for j, have in ipairs(e.t) do if have == w and j ~= i then taken = true end end
            if not taken then to[#to + 1] = { id = w, text = asc(w), icon = "", displayremoveoption = false } end
        end
        tr[2]:createDropDown(to, { height = h, startOption = e.t[i] or "none" })
        tr[2].handlers.onDropDownConfirmed = function(_, id)
            A.CompanionSetTrait(tok, i, id ~= "none" and id or nil)
            if kit.refresh then kit.refresh() end
        end
    end
    -- A NOTE ABOUT THEM
    local nr = dt:addRow(true, {})
    nr[1]:createText("About them", { color = TOK.label })
    local cur = s(e.x)
    nr[2]:createEditBox({ height = h, defaultText = asc(cur ~= "" and cur or "Type a line about them, then Enter"), maxChars = A.COMPANION.noteMax,
                          selectTextOnActivation = false })
    nr[2].handlers.onEditBoxDeactivated = function(_, typed)
        if typed == nil or typed == cur or typed == "Type a line about them, then Enter" then return end
        A.CompanionSetNote(tok, typed)
        if kit.refresh then kit.refresh() end
    end
    -- slice 2a (#265): THEIR STORY - lines of their past, FILL THE BLANKS, the draft (aic_past.lua)
    if A.PastDossierRows then A.PastDossierRows(dt, tok, name, kit) end
end

if A.GuardStore then A.GuardStore(TOKEN, save, A.CompanionHydrate, true) else A.CompanionHydrate() end
log("aic_companion.lua loaded")
