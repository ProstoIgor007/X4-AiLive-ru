-- aic_ranks_boardui.lua - DOCTRINE > RANKS as the approved RANKS canvas draws it (UI-CANVAS-7, approved by Ken 2026-11-04;
-- the "AiLive UI - Every Screen" canvas, Ranks artboard). The CORPS method in X4's own widgets, three columns:
--   left    THE LADDER - the seven ranks, senior first, each with its badge and who holds it in your corps (confirmed / acting)
--   middle  the rank picked, in full - commands, reports to, ships besides their own, DECIDES ON THEIR OWN, RESPONSIBLE FOR,
--           MUST ASK YOU FIRST, the first orders it unlocks, and what promotion to it requires
--   right   WHO HOLDS IT IN YOUR CORPS (OPEN THE ROSTER), and how promotion, reduction, the regulations and a field
--           promotion work
-- Every fact comes from the rank module (DoctrineTable, FIELD_MANUAL), the honours module's regulations
-- (HonoursRequirementsText) and the corps roster (CorpsRankOf) - nothing is restated here. Reading it changes nothing.
-- SETTINGS > OTHER > INTERFACE "Doctrine screen": BOARD (this) / CLASSIC (the folding guide in aic_hub.lua tabDoctrine).
-- ASCII only in every literal.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][RNKB] " .. tostring(m)) end end

local ui = AI_Influence._rnkbUI or { sel = nil }
AI_Influence._rnkbUI = ui

local C = {
    panel = { r = 7, g = 17, b = 29, a = 100 }, head = { r = 13, g = 63, b = 104, a = 100 }, card = { r = 11, g = 26, b = 43, a = 100 },
    sel = { r = 15, g = 45, b = 74, a = 100 }, cyan = { r = 79, g = 195, b = 255, a = 100 }, value = { r = 226, g = 240, b = 253, a = 100 },
    soft = { r = 207, g = 230, b = 251, a = 100 }, label = { r = 143, g = 182, b = 216, a = 100 }, dim = { r = 95, g = 143, b = 191, a = 100 },
    amber = { r = 245, g = 165, b = 36, a = 100 }, green = { r = 61, g = 220, b = 132, a = 100 }, white = { r = 255, g = 255, b = 255, a = 100 },
    clear = { r = 0, g = 0, b = 0, a = 0 },
}

local function list(t) return type(t) == "table" and t or {} end
local function split(s)
    local out = {}
    for part in tostring(s or ""):gmatch("[^;]+") do
        local p = part:gsub("^%s+", ""):gsub("%s+$", "")
        if p ~= "" then out[#out + 1] = p end
    end
    return out
end

-- pure: the rank table is also every officer's own briefing, where "the player" is the commander; on this board the commander
-- is the reader, so it reads "you" (live 455: "turning the player's intent into operations", "REPORTS TO the player alone")
function AI_Influence.DocBoardYou(s)
    if type(s) ~= "string" then return s end
    local t = s:gsub("The player's", "Your"):gsub("The player is", "You are"):gsub("The player has", "You have"):gsub("The player", "You")
    t = t:gsub("the player's", "your"):gsub("the player is", "you are"):gsub("the player has", "you have"):gsub("the player", "you")
    return t
end
local function yous(items)
    local out = {}
    for i, v in ipairs(items) do out[i] = AI_Influence.DocBoardYou(v) end
    return out
end
-- pure: the ranks (DoctrineTable order, junior first) + the roster -> the board's ladder, senior first, with holders
-- ranks: { key, title, abbr, ships, wings, c2, command, reports, authority, duties, approval, unlocks }
-- officers: the corps roster ({ token, name }); rankOf(o) -> rankKey, how, acting; reqText(key) -> "a; b; c" or nil
-- posts: { { rank = the post's rank, name, scope, holder = the holder's own rank title } } - officers acting in a post above
-- their rank (the corps chain's ACTING seats). Live 254: CORPS showed Yannet Keppel as Commodore - acting while the ladder,
-- which counts ranks held, showed no Commodore; the board now says who sits in a rank's posts as well.
function AI_Influence.DocBoardRanks(ranks, officers, rankOf, reqText, posts)
    local byKey, ladder = {}, {}
    for _, r in ipairs(list(ranks)) do
        if type(r) == "table" and r.key then
            local e = { key = tostring(r.key), title = tostring(r.title or r.key), abbr = tostring(r.abbr or ""), c2 = r.c2,
                        ships = tonumber(r.ships) or 0, wings = tonumber(r.wings) or 0,
                        command = AI_Influence.DocBoardYou(r.command), reports = AI_Influence.DocBoardYou(r.reports),
                        authority = yous(list(r.authority)), duties = yous(list(r.duties)), approval = yous(list(r.approval)), unlocks = list(r.unlocks),
                        reqs = {}, conf = {}, acting = {}, posts = {} }
            local req = reqText and reqText(e.key)
            e.reqs = split(req)
            byKey[e.key] = e
            table.insert(ladder, 1, e)   -- senior first
        end
    end
    for _, o in ipairs(list(officers)) do
        if type(o) == "table" and o.name and rankOf then
            local ok, rk, how, act = pcall(rankOf, o)
            local e = ok and rk and byKey[tostring(rk)] or nil
            if e then
                local holder = { token = o.token, name = tostring(o.name), how = how }
                if act then e.acting[#e.acting + 1] = holder else e.conf[#e.conf + 1] = holder end
            end
        end
    end
    -- live 260: the ladder read "LT 54 / 0 +16" - every seat flagged acting was counted, a Lieutenant in a Lieutenant's seat too.
    -- A post is listed only when its holder's own rank is junior to it (DoctrineTable runs junior first: lieutenant = 1).
    local order = {}
    for i, r in ipairs(list(ranks)) do if type(r) == "table" and r.key then order[tostring(r.key)] = i end end
    for _, p in ipairs(list(posts)) do
        local below = true
        if type(p) == "table" and p.hk and order[tostring(p.hk)] and order[tostring(p.rank)] then below = order[tostring(p.hk)] < order[tostring(p.rank)] end
        local e = below and type(p) == "table" and p.rank and byKey[tostring(p.rank)] or nil
        if e and p.name then e.posts[#e.posts + 1] = { name = tostring(p.name), scope = p.scope and tostring(p.scope) or nil, holder = p.holder and tostring(p.holder) or nil } end
    end
    for _, e in ipairs(ladder) do
        table.sort(e.posts, function(a, b) return a.name < b.name end)
        table.sort(e.conf, function(a, b) return a.name < b.name end)
        table.sort(e.acting, function(a, b) return a.name < b.name end)
    end
    return ladder, byKey
end

-- the words of one rank's ship line, as the canvas writes it
function AI_Influence.DocBoardRankShips(e)
    if not e or e.ships <= 0 then return "their own ship only" end
    return e.ships .. " ship" .. ((e.ships == 1) and "" or "s") .. " in " .. e.wings .. " wing" .. ((e.wings == 1) and "" or "s") .. " - of 64 at most"
end

function AI_Influence.DoctrineRanksBoardDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local asc = K.ascii or function(t) return tostring(t) end
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    -- CLAUDE NCM-1 UI (Ken 2026-11-07 DEC-141, canvas NcmRanks approved): RANKS - OFFICERS | NON-COMMISSIONED
    if A.NcmRankLadder then
        local sw = frame:addTable(3, { x = x, y = y, width = math.floor(w * 0.5), tabOrder = K.nextTab(), backgroundID = "solid", backgroundColor = C.panel })
        sw:setColWidthPercent(1, 30)
        sw:setColWidthPercent(2, 30)
        local sr = sw:addRow(true, { bgColor = C.clear })
        for i, v in ipairs({ { "officers", "OFFICERS" }, { "ncm", "NON-COMMISSIONED" } }) do
            local on = (ui.view or "officers") == v[1]
            sr[i]:createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.head, height = SY(22) })
                :setText(v[2], { halign = "center", color = on and C.cyan or C.label, fontsize = K.font(8) })
            sr[i].handlers.onClick = function() ui.view = v[1]; hub.refresh() end
        end
        sr[3]:createText("  RANKS", { color = C.dim, fontsize = K.font(7) })
        y, h = y + SY(30), h - SY(30)
        if ui.view == "ncm" then return A.NcmRanksBoardDraw(frame, x, y, w, h) end
    end
    local ranks = A.DoctrineTable and select(1, A.DoctrineTable()) or nil
    if type(ranks) ~= "table" then error("the rank module has not loaded") end
    local fm = type(A.FIELD_MANUAL) == "table" and A.FIELD_MANUAL or {}
    local rankOf = function(o) return A.CorpsRankOf(o, A._rankRegistry) end
    -- the corps chain's acting seats: who sits in a post above their own rank
    local posts = {}
    local st = A._corps
    local okL, L = pcall(function() return A.CorpsLayout and A.CorpsLayout() end)
    if type(st) == "table" and type(st.seat) == "table" and okL and type(L) == "table" and type(L.byId) == "table" then
        for bid, occ in pairs(st.seat) do
            local b = L.byId[bid]
            if type(occ) == "table" and occ.a and b and b.rank then
                posts[#posts + 1] = { rank = b.rank, name = occ.n, scope = b.scope, holder = (A.CorpsTitle and occ.r) and A.CorpsTitle(occ.r) or nil, hk = occ.r }
            end
        end
    end
    local officersOnly = A.CorpsOfficerList and A.CorpsOfficerList(A._corps, A._corpsOfficers) or A._corpsOfficers   -- CLAUDE NCM-1 UI
    local ladder, byKey = A.DocBoardRanks(ranks, officersOnly, A.CorpsRankOf and rankOf or nil, A.HonoursRequirementsText, posts)
    if not ui.sel or not byKey[ui.sel] then
        for _, e in ipairs(ladder) do if not ui.sel and (#e.conf + #e.acting) > 0 then ui.sel = e.key end end
        ui.sel = ui.sel or (ladder[#ladder] and ladder[#ladder].key)
    end
    local cur = byKey[ui.sel]
    local total, unposted = #list(officersOnly), 0
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right)
        local r = t:addRow(false, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. asc(title), { color = C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(false, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end

    local gap = SX(12)
    local lw = math.floor(w * 0.24)
    local rw = math.floor(w * 0.26)
    local mw = w - lw - rw - gap * 2
    local mx, rx = x + lw + gap, x + w - rw

    -- ================================================================ LEFT: THE LADDER
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 22)
    head(lt, 3, "THE LADDER")
    line(lt, 3, "  in your corps: confirmed / acting", C.dim, K.font(7))
    for _, e in ipairs(ladder) do
        local r = lt:addRow(true, { bgColor = C.clear })
        local on = (e.key == ui.sel)
        local icon = A.CorpsInsignia and A.CorpsInsignia(e.key, on and "sel" or "conf", "small")
        local b = r[1]:setColSpan(2):createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.head, height = 26 })
        if icon then b:setIcon(icon, { width = 33, height = 22, x = 3, y = 2 }) end
        b:setText(asc(e.abbr .. "  " .. e.title), { halign = "left", x = icon and 42 or 8, color = on and C.cyan or C.value, fontsize = K.font(9) })
        r[1].handlers.onClick = act(function() ui.sel = e.key end)
        -- live 258: Commodore read "0 / 0" while CORPS showed Yannet Keppel as Commodore (acting) - she acts in its post; the ladder says so
        local np = #(e.posts or {})
        r[3]:createText(#e.conf .. " / " .. #e.acting .. ((np > 0) and ("  +" .. np) or ""), { color = ((#e.conf + #e.acting + np) > 0) and C.value or C.dim, halign = "right", fontsize = K.font(8) })
    end
    line(lt, 3, "  " .. total .. " officer" .. ((total == 1) and "" or "s") .. " in your corps", C.dim, K.font(7))
    line(lt, 3, "  Acting: serving in the rank by your field promotion until their record meets it. Their substantive rank stays on file.", C.dim, K.font(7))
    local anyPost = false
    for _, e in ipairs(ladder) do if #(e.posts or {}) > 0 then anyPost = true end end
    if anyPost then line(lt, 3, "  +n: officers sitting in that rank's posts above their own rank (pick the rank to see who).", C.dim, K.font(7)) end

    -- ================================================================ MIDDLE: the rank in full
    local mt = tbl(3, { x = mx, y = y, width = mw, maxVisibleHeight = h })
    if cur then
        head(mt, 3, string.upper(cur.title) .. ((cur.c2 and cur.c2 ~= "") and ("  (" .. cur.c2 .. ")") or ""))
        local function kv(label, value)
            if not value or value == "" then return end
            local r = mt:addRow(false, { bgColor = C.clear })
            r[1]:createText("  " .. label, { color = C.label, fontsize = K.font(7) })
            r[2]:setColSpan(2):createText(asc(value), { color = C.value, fontsize = K.font(8), wordwrap = true })
        end
        kv("COMMANDS", cur.command)
        kv("REPORTS TO", cur.reports)
        kv("SHIPS BESIDES THEIR OWN", A.DocBoardRankShips(cur))
        local function section(title, items, empty)
            head(mt, 3, title)
            if #items == 0 then line(mt, 3, "    " .. empty, C.dim, K.font(7)) end
            for _, it in ipairs(items) do line(mt, 3, "    - " .. it, C.soft, K.font(8)) end
        end
        section("DECIDES ON THEIR OWN", cur.authority, "Nothing beyond their orders.")
        section("RESPONSIBLE FOR", cur.duties, "Carrying out their orders.")
        section("MUST ASK YOU FIRST", cur.approval, "Nothing needs your leave at this rank.")
        if #cur.unlocks > 0 then
            head(mt, 3, "THE FIRST RANK ALLOWED TO ORDER")
            line(mt, 3, "    " .. table.concat(cur.unlocks, ", "), C.soft, K.font(8))
        end
        head(mt, 3, "PROMOTION TO THIS RANK REQUIRES", (#cur.reqs > 0) and "a service day is one hour of play" or nil)
        if #cur.reqs == 0 then line(mt, 3, "    Every officer starts here - nothing is needed.", C.dim, K.font(8)) end
        for _, q in ipairs(cur.reqs) do line(mt, 3, "    - " .. q, C.soft, K.font(8)) end
    else
        line(mt, 3, "  The ranks are not to hand.", C.amber)
    end
    if hub.keepScroll then hub.keepScroll("rnkb_mid", mt) end

    -- ================================================================ RIGHT: who holds it, and how promotion works
    local rt = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    rt:setColWidthPercent(1, 82)   -- live 1108b448: the half-width title read "WHO HOLDS IT IN YOUR CO..."; the count needs little room
    head(rt, 2, "WHO HOLDS IT IN YOUR CORPS", cur and tostring(#cur.conf + #cur.acting) or nil)
    if cur then
        if (#cur.conf + #cur.acting) == 0 then line(rt, 2, "  Nobody in your corps holds it yet.", C.dim, K.font(8)) end
        for _, o in ipairs(cur.conf) do line(rt, 2, "  " .. o.name .. ((o.how == "by command") and "  (by command)" or ""), C.value, K.font(8)) end
        for _, o in ipairs(cur.acting) do line(rt, 2, "  " .. o.name .. "  (acting)", C.amber, K.font(8)) end
        if #cur.posts > 0 then
            head(rt, 2, "ACTING IN ITS POSTS", tostring(#cur.posts))
            for _, p in ipairs(cur.posts) do
                line(rt, 2, "  " .. p.name .. ((p.scope and (" - " .. p.scope)) or "") .. ((p.holder and (" (a " .. p.holder .. ")")) or ""), C.amber, K.font(8))
            end
        end
        local br = rt:addRow(true, { bgColor = C.clear })
        br[1]:setColSpan(2):createButton({ active = true, bgColor = C.head, highlightColor = C.sel, height = SY(18) })
            :setText("OPEN THE ROSTER", { halign = "center", fontsize = K.font(7) })
        br[1].handlers.onClick = act(function()
            local cu = A._corpsUI or {}
            A._corpsUI = cu
            cu.bview = "roster"
            cu.rankOpen = cu.rankOpen or {}
            cu.rankOpen[cur.key] = true
            hub.tab = "CORPS"
        end)
    end
    if type(fm.promote) == "string" and fm.promote ~= "" then
        head(rt, 2, "HOW PROMOTION WORKS")
        line(rt, 2, "  " .. fm.promote, C.label, K.font(7))
    end
    if hub.keepScroll then hub.keepScroll("rnkb_right", rt) end
end

-- ================================================================ CLAUDE NCM-1 UI: DOCTRINE > RANKS - NON-COMMISSIONED
-- The approved canvas (NcmRanks, Every Screen v76; Ken 2026-11-07 "I approve all of those ranks ... keep it"), in the same
-- three columns as the officers' board: THE LADDER (junior first, who holds each grade), THE RANK IN FULL, and what an NCM is.
-- Titles come from the rank module's NCM ladder in the names SETTINGS chose (A.NcmRankLadder); holders from the conversion's
-- own record (A.NcmProjection, recorded grades only). What the fleet does not do yet - NCM promotion, commissioning from the
-- ranks, advisors posted aboard - is said plainly instead of drawn as if it ran. The rank badges come in a later slice.
-- {e5} etc. name another grade in the chosen names (MARINE / NAVY).
local NCM_TEXT = {
    e1 = { duty = "You fly your own craft as ordered and learn your trade. You lead no one yet.",
        auth = { "fly, trade or mine their own craft as ordered", "defend their own craft when attacked" },
        resp = { "their craft's readiness", "keeping station in the section", "reporting what they see" },
        ask = { "leaving formation", "engaging when not ordered", "leaving the sector" },
        reports = "their section leader (a {e5}) or wing leader",
        promo = "{e2}: a first run of sorties flown, and no craft lost through their own fault." },
    e2 = { duty = "A qualified pilot or crew. You fly your own craft in a section and are trusted to follow without being watched.",
        auth = { "fly and fight their craft within the section's orders", "break off to save their craft, and report" },
        resp = { "their craft, and its kills recorded truthfully", "keeping their wingmate in sight" },
        ask = { "engaging outside the section's orders", "leaving the sector" },
        reports = "their section leader",
        promo = "{e3}: more sorties and engagements flown, and at least one kill or a sortie of note." },
    e3 = { duty = "The experienced hand: you fly your own craft, and the new pilots follow your lead without the rank to order them.",
        auth = { "as a {e2}", "take a new pilot under their wing when asked" },
        resp = { "steadying the new pilots", "reporting contacts" },
        ask = { "as a {e2}" },
        reports = "their section leader",
        promo = "{e4}, the first NCO grade: a record of engagements and kills, and their commanding officer's recommendation." },
    e4 = { duty = "Your first NCO stripes: you lead a PAIR - yourself and one craft - and you answer for your wingmate.",
        auth = { "tell their wingmate where to fly and when to break", "choose the pair's target within the section's orders" },
        resp = { "the pair's readiness and discipline", "reporting contacts with a position" },
        ask = { "taking the pair out of the section", "engaging beyond the section's orders" },
        reports = "their section leader (a {e5})",
        promo = "{e5}: a pair led well over many engagements." },
    e5 = { duty = "You lead a SECTION of up to three craft in the fight, and you train and look after the pilots in it.",
        auth = { "the section's formation and targets within the wing's orders", "detach a pair" },
        resp = { "the section's training, morale and discipline", "reporting up to the wing" },
        ask = { "anything beyond the wing's orders" },
        reports = "their wing leader (a {e6})",
        promo = "{e6}, the first Staff NCO grade: a section led through real fighting." },
    e6 = { duty = "You lead a WING of up to six small craft under the officer whose ship bases it. The officer gives the orders; you fly the wing to them.",
        auth = { "the wing's tactics within the officer's orders", "split the wing into sections" },
        resp = { "the wing's readiness, discipline and replacements", "the wing's reports to the officer" },
        ask = { "anything beyond the officer's orders", "leaving the officer's ship unescorted" },
        reports = "the officer whose ship bases the wing",
        promo = "{e7}: a wing led well through many engagements, and a place free in the grade." },
    e7 = { duty = "You lead a carrier's FLIGHT GROUP of two or three wings under its captain, and you set the standard every pilot in it flies to.",
        auth = { "task the group's wings within the captain's orders", "rotate wings for rest and repair" },
        resp = { "the group's training, rotations and readiness", "the pilots' standard" },
        ask = { "launching the group beyond the captain's orders" },
        reports = "the carrier's captain",
        promo = "{e8a} or {e8t}: the {smf}'s recommendation and the commanding officer's decision." },
    e8_advisor = { duty = "The CHIEF OF THE DECK aboard a carrier or a ship basing wings: the senior NCM aboard, with the ear of the captain on everything about the pilots.",
        auth = { "advise the captain on readiness, morale and discipline", "recommend NCM promotions up to {e7}" },
        resp = { "every NCM aboard", "the hangar" },
        ask = { "commanding anyone in battle - an advisor, not a commander" },
        reports = "the captain of the ship",
        promo = "{e9a}: a deck kept in order through hard service, and the {smf}'s recommendation." },
    e8_technical = { duty = "The senior tactical expert of the small craft: you lead the flight groups in action when the captain gives you the fight.",
        auth = { "lead several flight groups in one action under the captain's orders" },
        resp = { "the craft's tactics and the lessons from each fight" },
        ask = { "anything beyond the captain's orders" },
        reports = "the captain of the ship",
        promo = "{e9t}: a record of leading the craft in real fighting, and the {smf}'s recommendation." },
    e9_advisor = { duty = "The senior enlisted advisor to a flag officer's command: you speak for every NCM in it, to the commodore or admiral.",
        auth = { "advise the flag officer on NCM readiness, morale and discipline", "recommend promotions to {e8a} and {e8t}" },
        resp = { "every NCM in the command" },
        ask = { "commanding anyone in battle" },
        reports = "the flag officer of the command",
        promo = "The {smf} is appointed by you from among them." },
    e9_technical = { duty = "The fleet's top small-craft fighting expert - the pilot the others measure themselves against.",
        auth = { "lead the largest small-craft actions under the flag officer's orders" },
        resp = { "the fleet's small-craft tactics" },
        ask = { "anything beyond the flag officer's orders" },
        reports = "the flag officer of the command",
        promo = "The top of the fighting track." },
    fleet_chief = { duty = "The FLEET CHIEF office: one {e9a} speaks to the Admiral for every NCM in the fleet.",
        auth = { "advise the Admiral on NCM careers, morale and discipline", "recommend promotions to the two senior grades", "speak for an NCM in a disciplinary case" },
        resp = { "every NCM in the fleet" },
        ask = { "commanding anyone - an advisor, not a commander" },
        reports = "the Admiral (you)",
        promo = "Appointed by you from among the senior advisors ({e9a})." },
}
local NCM_GROUP = { junior = "JUNIOR", nco = "NCO", staff_nco = "STAFF NCO" }

-- pure: the ladder in the chosen names + the projection -> rows junior first, each with its holders (recorded grades only)
function AI_Influence.NcmBoardRows(ladder, projection)
    local rows, names = {}, {}
    for _, r in ipairs(list(ladder)) do
        if type(r) == "table" and r.key then
            local e = { key = tostring(r.key), title = tostring(r.title or r.key), abbr = tostring(r.abbr or ""), grade = tonumber(r.grade),
                        track = r.track, office = r.office == true, scope = r.scope, group = r.group, holders = {} }
            rows[#rows + 1] = e
            names[e.key] = e.title
        end
    end
    local active = type(projection) == "table" and projection.active == true
    if active then
        for _, p in ipairs(projection) do
            if type(p) == "table" and p.gradeSource == "recorded" and tonumber(p.grade) then
                for _, e in ipairs(rows) do
                    if not e.office and e.grade == tonumber(p.grade) and (not e.track or e.track == p.track) then
                        e.holders[#e.holders + 1] = { name = tostring(p.name or "?"), craft = p.craft and tostring(p.craft) or nil }
                        break
                    end
                end
            end
        end
        for _, e in ipairs(rows) do table.sort(e.holders, function(a, b) return a.name < b.name end) end
    end
    return rows, names, active
end

local function ncmWords(text, names)
    local alias = { e8a = "e8_advisor", e8t = "e8_technical", e9a = "e9_advisor", e9t = "e9_technical", smf = "fleet_chief" }
    return (tostring(text or ""):gsub("{(%w+)}", function(k) return names[alias[k] or k] or k end))
end

function AI_Influence.NcmRanksBoardDraw(frame, x, y, w, h)
    local A = AI_Influence
    local hub = AIC_Hub_Menu
    local K = hub.kit
    local asc = K.ascii or function(t) return tostring(t) end
    local Helper = rawget(_G, "Helper")
    local SX, SY = Helper.scaleX, Helper.scaleY
    local nameSet = A.NCM_RANK_NAMES or "marine"
    local okP, proj = pcall(function() return A.NcmProjection and A.NcmProjection() end)
    local rows, names, active = A.NcmBoardRows(A.NcmRankLadder(nameSet), okP and proj or nil)
    local byKey = {}
    for _, e in ipairs(rows) do byKey[e.key] = e end
    if not ui.ncmSel or not byKey[ui.ncmSel] then
        for _, e in ipairs(rows) do if not ui.ncmSel and #e.holders > 0 then ui.ncmSel = e.key end end
        ui.ncmSel = ui.ncmSel or (rows[1] and rows[1].key)
    end
    local cur = byKey[ui.ncmSel]
    local function act(fn) return function() local ok, e = pcall(fn); if not ok then log("action failed: " .. tostring(e)) end; hub.refresh() end end
    local function tbl(cols, props)
        props.tabOrder = K.nextTab()
        props.backgroundID, props.backgroundColor = "solid", C.panel
        return frame:addTable(cols, props)
    end
    local function head(t, cols, title, right, col)
        local r = t:addRow(false, { bgColor = C.head })
        r[1]:setColSpan(right and (cols - 1) or cols):createText("  " .. asc(title), { color = col or C.soft, fontsize = K.font(9) })
        if right then r[cols]:createText(asc(right), { color = C.label, fontsize = K.font(7), halign = "right" }) end
    end
    local function line(t, cols, text, col, fs)
        local r = t:addRow(false, { bgColor = C.clear })
        r[1]:setColSpan(cols):createText(asc(text), { color = col or C.label, fontsize = fs or K.font(8), wordwrap = true })
    end
    local gap = SX(12)
    local lw = math.floor(w * 0.24)
    local rw = math.floor(w * 0.26)
    local mw = w - lw - rw - gap * 2
    local mx, rx = x + lw + gap, x + w - rw

    -- ---- LEFT: THE LADDER - NON-COMMISSIONED (junior first, as the canvas)
    local lt = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    lt:setColWidthPercent(3, 18)
    head(lt, 3, "THE LADDER - NON-COMMISSIONED")
    line(lt, 3, "  small craft: fighters, scouts, S traders and miners", C.dim, K.font(7))
    local total = 0
    for _, e in ipairs(rows) do
        total = total + #e.holders
        local r = lt:addRow(true, { bgColor = C.clear })
        local on = (e.key == ui.ncmSel)
        -- the badge drawn by tools/gen_corps_art.py; a new icon registers only when the game starts, so until then: text
        local icon = "aic_corps_incm_" .. e.key
        if not (A.CorpsIconValid and A.CorpsIconValid(icon)) then icon = nil end
        local b = r[1]:setColSpan(2):createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.head, height = 26 })
        if icon then b:setIcon(icon, { width = 22, height = 22, x = 3, y = 2 }) end
        b:setText(asc(e.abbr .. "  " .. e.title), { halign = "left", x = icon and 32 or 8, color = on and C.cyan or C.value, fontsize = K.font(9) })
        r[1].handlers.onClick = act(function() ui.ncmSel = e.key end)
        local held = e.office and "office" or (active and tostring(#e.holders) or "-")
        r[3]:createText(held, { color = (#e.holders > 0) and C.value or C.dim, halign = "right", fontsize = K.font(8) })
    end
    if active then
        line(lt, 3, "  " .. total .. " non-commissioned member" .. ((total == 1) and "" or "s") .. " in your fleet", C.dim, K.font(7))
    else
        line(lt, 3, "  Your small-craft pilots serve as officers (SETTINGS > MILITARY > PERSONNEL), so nobody holds these grades.", C.amber, K.font(7))
    end

    -- ---- MIDDLE: THE RANK IN FULL
    local mt = tbl(3, { x = mx, y = y, width = mw, maxVisibleHeight = h })
    local tx = cur and NCM_TEXT[cur.key]
    if cur and tx then
        local grp = cur.office and "THE FLEET CHIEF" or ((NCM_GROUP[cur.group] or "") .. ((cur.track == "advisor") and " - ADVISOR" or ((cur.track == "technical") and " - FIGHTING" or "")))
        head(mt, 3, string.upper(cur.title) .. "  (" .. cur.abbr .. ")", (cur.grade and ("E-" .. cur.grade .. "  ") or "") .. grp)
        line(mt, 3, "  " .. ncmWords(tx.duty, names), C.soft, K.font(8))
        local function section(title, items, col)
            head(mt, 3, title, nil, col)
            for _, it in ipairs(items or {}) do line(mt, 3, "    - " .. ncmWords(it, names), C.soft, K.font(8)) end
        end
        section("DECIDES ON THEIR OWN", tx.auth, C.green)
        section("RESPONSIBLE FOR", tx.resp)
        section("MUST ASK FIRST", tx.ask, C.amber)
        head(mt, 3, "LEADS / REPORTS TO")
        if cur.scope then line(mt, 3, "    " .. cur.scope, C.soft, K.font(8)) end
        line(mt, 3, "    Reports to: " .. ncmWords(tx.reports, names), C.label, K.font(8))
        head(mt, 3, "PROMOTION TO THIS RANK", "not yet open in your fleet")
        line(mt, 3, "    " .. ncmWords(tx.promo, names), C.soft, K.font(8))
        line(mt, 3, "    Promotion in the non-commissioned ranks is not yet open; today's grades were set once from each pilot's own record.", C.dim, K.font(7))
        head(mt, 3, "WHO HOLDS IT IN YOUR FLEET", (active and not cur.office) and tostring(#cur.holders) or nil)
        if cur.office then
            line(mt, 3, "    The office is not yet open in your fleet.", C.dim, K.font(8))
        elseif not active then
            line(mt, 3, "    Nobody - your small-craft pilots serve as officers.", C.dim, K.font(8))
        elseif #cur.holders == 0 then
            line(mt, 3, "    Nobody in your fleet holds it yet.", C.dim, K.font(8))
        end
        for _, o in ipairs(cur.holders) do line(mt, 3, "    " .. o.name .. (o.craft and ("  - " .. o.craft) or ""), C.value, K.font(8)) end
        local gi = cur.grade or 9
        head(mt, 3, "COMMISSION FROM THE RANKS", "not yet open in your fleet", { r = 240, g = 195, b = 90, a = 100 })
        local cfr = (gi < 4) and "Not from this rank: a commission is open from {e4}, the first rank that leads."
            or ((gi < 6) and "From this rank: their commanding officer recommends, you grant it, they pass the officer course - and go down and over to Lieutenant, every record and decoration with them."
            or ((gi < 8) and "From this rank, with credit: their years as a Staff NCO count as service on their first officer board. They still enter as Lieutenant."
            or "The senior route: one exam shorter, their service counted in full on the first board - and they still enter as Lieutenant."))
        line(mt, 3, "    " .. ncmWords(cfr, names), C.soft, K.font(8))
        head(mt, 3, "WHERE THEY SERVE")
        local aboard = (cur.track == "advisor" or cur.office)
            and "Aboard the ship: they leave the cockpit and join its crew, and a crew member already aboard takes their craft. Postings aboard are not yet open in your fleet."
            or ((cur.track == "technical") and "Still in the cockpit: the fighting track keeps flying and leads the craft in action from its own."
            or "In the cockpit: they fly their own craft, based on the ship that carries their wing.")
        line(mt, 3, "    " .. aboard, C.soft, K.font(8))
    else
        line(mt, 3, "  The non-commissioned ranks are not to hand.", C.amber)
    end
    if hub.keepScroll then hub.keepScroll("rnkb_ncm_mid", mt) end

    -- ---- RIGHT: what an NCM is
    local rt = tbl(1, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    local cards = {
        { "WHAT IS AN NCM?", "A non-commissioned member: everyone in your fleet who is not an officer. Every small craft you own - fighter, scout, S trader or miner - is flown by an NCM. They serve in small craft their whole career and rise by what they do: sorties, kills, engagements, service." },
        { "WHAT IS AN NCO? A STAFF NCO?", "An NCO ({e4}, {e5}) is an NCM who LEADS - a pair, a section. A Staff NCO ({e6} and up) leads wings and flight groups and, at the top, advises the officers: the {e8a} aboard a carrier, the {e9a} beside a flag officer." },
        { "OFFICERS AND NCMs - THE DIFFERENCE", "Officers command ships, formations and operations by commission. NCMs fly the small craft, lead small teams and know the trade better than anyone. An NCM never commands an officer or a ship bigger than a small craft; their wing flies under the officer whose ship bases it." },
        { "COMMISSIONING FROM THE RANKS", "An ambitious NCM from {e4} up may seek a commission - whether they want one is their own character. They go DOWN AND OVER to Lieutenant, whatever their rank. Not yet open in your fleet." },
        { "YOUR SMALL-CRAFT OFFICERS", "Every officer who flew a small craft became an NCM at the grade their own record earned - not their old officer rank. Their decorations stayed, and a chain post they held passed on, announced." },
    }
    for _, c in ipairs(cards) do
        head(rt, 1, c[1], nil, C.cyan)
        line(rt, 1, "  " .. ncmWords(c[2], names), C.soft, K.font(7))
    end
    head(rt, 1, "SETTINGS")
    line(rt, 1, "  MILITARY > PERSONNEL - Small-craft pilots serve as: " .. ((A.NCM_CREW_MODE == 0) and "OFFICERS" or "NON-COMMISSIONED MEMBERS")
        .. ". Enlisted rank names: " .. ((nameSet == "navy") and "NAVY" or "MARINE") .. ".", C.label, K.font(7))
    if hub.keepScroll then hub.keepScroll("rnkb_ncm_right", rt) end
end

if DebugError then DebugError("[AICHAT][RNKB] aic_ranks_boardui.lua loaded") end
