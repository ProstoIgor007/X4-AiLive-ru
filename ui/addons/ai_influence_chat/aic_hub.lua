-- ============================================================================================
-- AI INFLUENCE HUB  -  #423 (design 1g / 1h / 1i / 1j)
--
-- ONE tabbed menu holding DOSSIER / INFLUENCE / INTEL / NEWS / FLEET / SETTINGS, per the design
-- bundle's navigation model ("the hub is one new menu, not five"). Built on the same proven
-- render pattern as aic_menu.lua: read Helper LAZILY (it is nil at file load), register the
-- moment Helper exists, then OpenMenu -> onShowMenu -> createFrameHandle -> frame:display().
--
-- EVERY VALUE ON EVERY TAB COMES FROM AN AI_Influence.Hub* ACCESSOR IN aic_uix.lua. There is no
-- placeholder text standing in for a number, and no tab invents state it cannot read. Where the
-- engine genuinely does not produce something yet (SPEC-409 stages 2-3, SPEC-370 order
-- receipts), the tab SAYS SO by name instead of drawing an empty frame that looks broken or,
-- worse, a plausible number that is a lie. That is the project's standing rule and it is the
-- whole reason the Influence tab reads the way it does.
--
-- WIDGET VOCABULARY IS DELIBERATELY LIMITED to calls aic_menu.lua already proves in-game:
-- addTable / setColWidthPercent / addRow / createText / createButton / setColSpan /
-- maxVisibleHeight / backgroundID+backgroundColor / Helper.scaleX / Helper.scaleY.
-- createIcon is NOT used - we have never called it and the design only needs it for 1c.
-- ============================================================================================

local Helper = rawget(_G, "Helper")
local function refreshHelper() if not Helper then Helper = rawget(_G, "Helper") end return Helper end

AIC_Hub_Menu = {
    name  = "AIC_Hub",
    layer = 4,                       -- the layer aic_menu.lua is proven to render on
    active = false,
    tab = "DOSSIER",
    selFaction = nil,                -- Dossier: which faction row is selected
    newsFilter = "ALL",
}
local hub = AIC_Hub_Menu

local function log(m) if DebugError then DebugError("[AICHAT][HUB] " .. tostring(m)) end end

-- ---- Design tokens. Same values as aic_menu.lua's TOK (README token table, hex -> rgb) so the
-- two surfaces cannot drift apart. Kept local rather than shared because these files load in a
-- fixed order and a cross-file upvalue would couple them for no benefit.
local TOK = {
    panel      = { r =   3, g =  10, b =  18, a = 90 },   -- rgba(3,10,18,.90) framed panel
    plate      = { r =   8, g =  10, b =  14, a = 72 },
    border     = { r =  23, g =  69, b = 109, a = 100 },  -- #17456d
    header     = { r =  15, g =  82, b = 136, a = 60 },   -- section-header bar fade start
    track      = { r =  23, g =  69, b = 109, a = 70 },
    chip       = { r =  15, g =  82, b = 136, a = 55 },
    chipUnk    = { r =  15, g =  82, b = 136, a = 18 },
    sel        = { r =  26, g = 122, b = 194, a = 100 },  -- #1a7ac2 selection
    btn        = { r =  15, g =  82, b = 136, a = 100 },  -- #0f5288
    label      = { r = 143, g = 182, b = 216, a = 100 },  -- #8fb6d8
    value      = { r = 226, g = 240, b = 253, a = 100 },  -- #e2f0fd
    heading    = { r = 207, g = 230, b = 251, a = 100 },  -- #cfe6fb
    accent     = { r = 124, g = 200, b = 255, a = 100 },  -- #7cc8ff
    good       = { r =  70, g = 217, b =  92, a = 100 },  -- #46d95c
    npc        = { r = 255, g = 176, b =  84, a = 100 },  -- #ffb054
    bad        = { r = 226, g =  96, b =  76, a = 100 },  -- #e2604c
    dim        = { r = 120, g = 140, b = 160, a = 100 },
}

-- #597 DOCTRINE: the player's field manual - the ranks and their responsibilities, and a blank SMESC operation order
local TABS = { "DOSSIER", "POWER", "INFLUENCE", "INTEL", "NEWS", "INBOX", "FLEET", "CORPS", "GOVERNMENT", "DOCTRINE", "SETTINGS", "WORLD", "DEBUG" }
local TAB_NEEDS = { GOVERNMENT = function() local br = rawget(_G, "AI_Influence"); return hub.extraTabs and hub.extraTabs.GOVERNMENT and br and type(br.GovernmentLine) == "function" end, INBOX = function() return hub.extraTabs and hub.extraTabs.INBOX ~= nil end }   -- GB1   -- INBOX-1
function hub.tabShown(name) local need = TAB_NEEDS[name]; return need == nil or (need() and true or false) end   -- GB1
   -- SETUP-1 WORLD: aic_world_boardui.lua   -- #673 CORPS: aic_corps_ui.lua; #726 DEBUG: aic_truth_ui.lua; #786 POWER: aic_power.lua

-- ASCII ONLY IN RENDERED LITERALS (#422). A UTF-8 dash comes out of Zekton as a box glyph; Ken's
-- 2026-08-05 screenshot was exactly that. Every string in this file is 7-bit by construction and
-- tools/glyphgate.py now sweeps this file to keep it that way.
-- U+00C0-U+00FF (UTF-8 \195 + one byte) -> the plain letter, so a name keeps its letters ("Boron", not "Bor n")
local LATIN1 = {}
do
    local base = "AAAAAAACEEEEIIIIDNOOOOOxOUUUUYTsaaaaaaaceeeeiiiidnooooo/ouuuuyty"
    for i = 0, 63 do LATIN1[string.char(128 + i)] = base:sub(i + 1, i + 1) end
    LATIN1[string.char(128 + 6)], LATIN1[string.char(128 + 38)] = "AE", "ae"
    LATIN1[string.char(128 + 30)], LATIN1[string.char(128 + 31)], LATIN1[string.char(128 + 62)] = "Th", "ss", "th"
end
local function ascii(s)
    s = tostring(s or "")
    -- model text carries typographic punctuation; byte by byte, one curly apostrophe became THREE spaces ("I   m",
    -- "hard   won" - live NEWS story 2026-10-27). Fold it to its plain form first (aic_plaintext #671), accented Latin
    -- letters to their base letter, then any other multi-byte character to one space.
    if AI_Influence and AI_Influence.PlainText then s = AI_Influence.PlainText(s) end
    -- 739 (GitHub #139): a Cyrillic letter stays (X4's font draws it); 974 (#178): so does an accented Latin letter - only a
    -- letter KeepGlyph refuses folds to its base letter; any other multi-byte character is one space
    local A = rawget(_G, "AI_Influence")
    local keep = A and A.KeepGlyph
    s = s:gsub("\195([\128-\191])", function(c) local ch = "\195" .. c; if keep and keep(ch) then return ch end return LATIN1[c] end)
    s = s:gsub("[\194-\244][\128-\191]*", function(ch) return (keep and keep(ch)) and ch or " " end)
    local out = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local b = ch:byte(1)
        out[#out + 1] = (#ch == 1 and b >= 32 and b <= 126) and ch or (#ch > 1 and ch) or " "
    end
    return (table.concat(out):gsub("%s+$", ""))
end

local NL = string.char(10)   -- newline, kept out of literals so patches cannot break it

local function clip(s, n)
    s = ascii(s)
    local A = rawget(_G, "AI_Influence")
    if A and A.UClip then return A.UClip(s, n) end   -- 739: count letters, never cut one in half
    if #s > n then return s:sub(1, n - 3) .. "..." end
    return s
end

-- ============================================================================================
-- Small render primitives. Each returns the y AFTER what it drew, so callers stack by
-- assignment rather than by tracking offsets - the pattern that kept the comm-link's regions
-- from drifting (#380/#385).
-- ============================================================================================

local function nextTab() hub._tab = (hub._tab or 0) + 1; return hub._tab end

-- ---- FONT SIZES ARE NOT PIXELS, AND THIS COST A ROUND IN-GAME TO LEARN.
-- X4's fontsize unit runs about 9 to 13 (vanilla config tables: standardFontSize 9-10,
-- headerFontSize 13, and Helper.scaleFont is what scales it). Helper.scaleY is PIXEL geometry.
-- The first in-game pass passed Helper.scaleY(18) as a fontsize, which rendered at roughly
-- double size: every section header overflowed its own bar and collided with the row beneath.
-- Nothing static could have caught it - the harness stubs return numbers and both calls are
-- numbers. Only the running game shows a font that does not fit.
local function font(size)
    local ok, v = pcall(function() return Helper.scaleFont("Zekton", size) end)
    if ok and type(v) == "number" and v > 0 then return v end
    return size
end

-- One text row's height in real pixels, from the engine's own standard rather than a guess.
local function rowH(mult)
    local base = tonumber(Helper.standardTextHeight) or 19
    return Helper.scaleY(math.floor(base * (mult or 1)))
end

-- How many lines a wrapped string will occupy. Deliberately CONSERVATIVE: it assumes a narrow
-- average glyph so the estimate runs HIGH. Over-counting pushes the next block down
-- harmlessly; under-counting overlaps it - and overlap is the whole defect class this layout
-- pass exists to remove. Same bias aic_menu.lua's _wrapLines uses, for the same reason.
local function textLines(text, w, size)
    local px = math.max(4, Helper.scaleX(math.floor((size or 10) * 0.62)))
    local cpl = math.max(12, math.floor(w / px))
    local n = math.ceil(#ascii(text) / cpl)
    return (n > 0) and n or 1
end

-- A section header: full-width bar, uppercase, rule beneath. The bar is what distinguishes it,
-- not the size - the design's own scale puts the header (18) BELOW the body (19-21).
local function sectionHeader(frame, x, y, w, text)
    local t = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y, width = w,
                                  backgroundID = "solid", backgroundColor = TOK.header,
                                  highlightMode = "off" })
    t:addRow(false, {})[1]:createText("  " .. string.upper(ascii(text)),
                                      { color = TOK.heading, fontsize = font(12) })
    return y + rowH(1) + Helper.scaleY(10)
end

-- A meter is TWO one-row tables, never a drawn graphic (design: "in X4 each is a one-row table
-- with a background colour"). Always paired with a numeric readout by the caller.
local function meter(frame, x, y, w, h, pct, fill)
    pct = math.max(0, math.min(1, tonumber(pct) or 0))
    local track = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y, width = w,
                                      backgroundID = "solid", backgroundColor = TOK.track,
                                      highlightMode = "off" })
    track:addRow(false, {})[1]:createText("", { height = h })
    if pct > 0 then
        local fw = math.max(2, math.floor(w * pct))
        local bar = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y, width = fw,
                                        backgroundID = "solid", backgroundColor = fill or TOK.sel,
                                        highlightMode = "off" })
        bar:addRow(false, {})[1]:createText("", { height = h })
    end
    return y + h
end

-- label-left / value-right, the vanilla row shape the chrome rules describe.
local function kvRow(frame, x, y, w, label, value, vcolor)
    local t = frame:addTable(2, { tabOrder = nextTab(), x = x, y = y, width = w, highlightMode = "off" })
    t:setColWidthPercent(1, 42)
    -- (last column left variable: reserveScrollBar needs one, #519)
    local r = t:addRow(false, {})
    r[1]:createText(ascii(label), { color = TOK.label })
    r[2]:createText(ascii(value), { color = vcolor or TOK.value, halign = "right" })
    return y + rowH(1) + Helper.scaleY(5)
end

-- One paragraph of explanatory prose, wrapped. Advances by the number of lines it will actually
-- occupy - a wrapped paragraph advancing one row's worth is how the first pass put the Dossier's
-- explanation on top of its own header.
local function note(frame, x, y, w, text, color)
    local t = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y, width = w, highlightMode = "off" })
    t:addRow(false, {})[1]:createText(ascii(text), { color = color or TOK.label, wordwrap = true })
    return y + rowH(textLines(text, w)) + Helper.scaleY(4)
end

-- THE HONEST-EMPTY BLOCK. Used wherever the engine does not yet produce what the design draws.
-- It names the spec that would fill it, so the screen reads as "not built yet" rather than
-- "broken" - and so nobody later mistakes an empty panel for a rendering bug.
local function notBuilt(frame, x, y, w, what, why)
    y = note(frame, x, y, w, what, TOK.npc)
    -- `why` is a COMPLETE clause supplied by the caller. An earlier version appended a fixed
    -- "has not been built" here, which produced "the newscast has not produced an item this
    -- session has not been built" on screen. Prose assembled from fragments reads like a bug
    -- even when the logic is right.
    y = note(frame, x, y + Helper.scaleY(4), w,
             -- In character: say WHY it is empty as a fact of the world, never explain the UI.
             "Nothing on record yet - " .. why .. ". No figure is shown that nobody has reported.",
             TOK.dim)
    return y + Helper.scaleY(8)
end

-- ============================================================================================
-- TABS
-- ============================================================================================

-- ---- 1g DOSSIER ---------------------------------------------------------------------------
local function tabDossier(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    local leftW = math.floor(w * 0.30)
    local rightX = x + leftW + Helper.scaleX(20)
    local rightW = w - leftW - Helper.scaleX(20)

    local facs
    if br then pcall(function() facs = br.HubFactions and br.HubFactions() end) end

    -- LEFT: the faction list.
    local ly = sectionHeader(frame, x, y, leftW, "factions")
    if type(facs) ~= "table" then
        notBuilt(frame, x, ly, leftW,
                 "No faction standings have arrived yet.",
                 "no standings have been reported to you yet")
    else
        if not hub.selFaction then hub.selFaction = facs[1] and facs[1].id end
        local lt = frame:addTable(2, { tabOrder = nextTab(), x = x, y = ly, width = leftW,
                                       maxVisibleHeight = h - (ly - y) - Helper.scaleY(10),
                                       backgroundID = "solid", backgroundColor = TOK.panel })
        lt:setColWidthPercent(1, 62)
        -- (last column left variable: reserveScrollBar needs one, #519)
        for _, f in ipairs(facs) do
            local sel = (f.id == hub.selFaction)
            local r = lt:addRow(true, {})
            local band = (f.rel >= 0.125 and TOK.good) or (f.rel <= -0.125 and TOK.bad) or TOK.label
            local fid = f.id
            -- BOTH cells are buttons carrying bgColor. Row-level handlers are NOT a vanilla
            -- pattern (zero occurrences of row.handlers.* across the shipped ui/), and selection
            -- in this design is "a bright blue row fill, not an outline or a check mark" - two
            -- filled buttons give exactly that AND make the whole row a click target.
            -- A faction with no contact renders DESATURATED, per the design - it is a state
            -- worth seeing, not a row to hide.
            local nameCol = sel and TOK.value or (f.contact and TOK.value or TOK.dim)
            r[1]:createButton({ active = true, bgColor = sel and TOK.sel or nil })
                :setText(clip(f.name, 22), { halign = "left", color = nameCol })
            r[1].handlers.onClick = function() hub.selFaction = fid; hub.refresh() end
            r[2]:createButton({ active = true, bgColor = sel and TOK.sel or nil })
                :setText(((f.shown >= 0) and "+" or "") .. tostring(f.shown),
                         { halign = "right", color = sel and TOK.value or (f.contact and band or TOK.dim) })
            r[2].handlers.onClick = function() hub.selFaction = fid; hub.refresh() end

            -- Second line of the same entry: representative left, band word right. Drawn as a
            -- non-interactive row so the pair reads as one block without doubling click targets.
            local r2 = lt:addRow(false, {})
            r2[1]:createText("  " .. clip(f.rep or "- no contact -", 26),
                             { color = TOK.label, fontsize = font(9) })
            r2[2]:createText(clip(f.contact and f.word or "Unknown", 12),
                             { color = f.contact and band or TOK.dim, halign = "right",
                               fontsize = font(9) })
        end
    end

    -- RIGHT: the selected faction, then the memory chronicle.
    local ry = y
    local sel
    if type(facs) == "table" then
        for _, f in ipairs(facs) do if f.id == hub.selFaction then sel = f end end
    end
    if sel then
        local ht = frame:addTable(1, { tabOrder = nextTab(), x = rightX, y = ry, width = rightW,
                                       highlightMode = "off" })
        ht:addRow(false, {})[1]:createText(ascii(sel.name), { color = TOK.heading })
        ry = ry + Helper.scaleY(28)

        -- "Administrator Nerra - Strategic Liaison - Tier 3 - last spoke 2 h ago" in the design.
        -- Only the parts the engine can actually answer are printed: the representative's name is
        -- real (initiative index), the rest is not tracked per faction yet and a plausible
        -- placeholder would be a lie the player cannot distinguish from data.
        local ctxline = sel.rep and (ascii(sel.rep) .. " - your contact")
                        or "No contact established with this faction."
        local cl = frame:addTable(1, { tabOrder = nextTab(), x = rightX, y = ry, width = rightW,
                                       highlightMode = "off" })
        cl:addRow(false, {})[1]:createText(ctxline, { color = TOK.label, fontsize = font(9) })
        ry = ry + Helper.scaleY(26)

        ry = sectionHeader(frame, rightX, ry, rightW, "standing")
        ry = kvRow(frame, rightX, ry, rightW, "Relation",
                   ((sel.shown >= 0) and "+" or "") .. tostring(sel.shown) .. "   " .. sel.word,
                   (sel.rel >= 0.125 and TOK.good) or (sel.rel <= -0.125 and TOK.bad) or TOK.value)
        ry = meter(frame, rightX, ry, rightW, math.max(3, Helper.scaleY(9)), sel.frac,
                   (sel.rel >= 0.125 and TOK.good) or (sel.rel <= -0.125 and TOK.bad) or TOK.sel)
        ry = note(frame, rightX, ry + Helper.scaleY(4), rightW,
                  "-30 HOSTILE            0            +30 ALLY", TOK.dim)
        ry = ry + Helper.scaleY(6)
    end

    -- WHAT THEY KNOW ABOUT YOU - the same gate the conversation uses, so the chips cannot
    -- disagree with what she actually says.
    local knows
    if br then pcall(function() knows = br.RailKnows and br.RailKnows() end) end
    ry = sectionHeader(frame, rightX, ry, rightW, "what they know about you")
    if type(knows) == "table" and #knows > 0 then
        for i = 1, math.min(6, #knows) do
            local ct = frame:addTable(1, { tabOrder = nextTab(), x = rightX, y = ry, width = rightW,
                                           backgroundID = "solid",
                                           backgroundColor = knows[i].unknown and TOK.chipUnk or TOK.chip,
                                           highlightMode = "off" })
            ct:addRow(false, {})[1]:createText("  " .. clip(knows[i].t, 70),   -- #764 a fixed-height chip: the whole fact on hover
                                               { color = knows[i].unknown and TOK.label or TOK.value, mouseOverText = ascii(knows[i].t) })
            ry = ry + Helper.scaleY(24)
        end
        ry = note(frame, rightX, ry + Helper.scaleY(2), rightW,
                  "Bands are coarsened - they never see your exact numbers.", TOK.dim)
    else
        ry = note(frame, rightX, ry, rightW,
                  "Nothing on file. Open a comm-link and they will start forming an opinion.", TOK.dim)
    end

    -- MEMORIES & GRUDGES - card.facts, 1:1 onto the design's table.
    ry = ry + Helper.scaleY(8)
    ry = sectionHeader(frame, rightX, ry, rightW, "memories & grudges")
    local mems
    if br then pcall(function() mems = br.HubMemories and br.HubMemories(40) end) end
    local mt = frame:addTable(5, { tabOrder = nextTab(), x = rightX, y = ry, width = rightW,
                                   maxVisibleHeight = math.max(Helper.scaleY(80), (y + h) - ry),
                                   backgroundID = "solid", backgroundColor = TOK.panel })
    mt:setColWidthPercent(1, 12)
    mt:setColWidthPercent(2, 16)
    mt:setColWidthPercent(3, 48)
    mt:setColWidthPercent(4, 12)
    -- (last column left variable: reserveScrollBar needs one, #519)
    local hr = mt:addRow(false, {})
    hr[1]:createText("WHEN",   { color = TOK.label })
    hr[2]:createText("KIND",   { color = TOK.label })
    hr[3]:createText("EVENT",  { color = TOK.label })
    hr[4]:createText("WEIGHT", { color = TOK.label, halign = "right" })
    hr[5]:createText("DECAY",  { color = TOK.label, halign = "right" })
    if type(mems) == "table" then
        for _, m in ipairs(mems) do
            local r = mt:addRow(false, {})
            local kc = (m.sign < 0 or m.kind == "GRUDGE") and TOK.bad or TOK.good
            -- #268 SPEC-CLOCK-UNITS-1: m.day is an hour stamp (A.GameDay); it reads as how long ago, like every other screen
            local today, md = AI_Influence.GameDay and tonumber(AI_Influence.GameDay()), tonumber(m.day)
            local when = (today and md and AI_Influence.TimeAgo) and AI_Influence.TimeAgo(today - md) or ""
            r[1]:createText(when, { color = TOK.dim })
            r[2]:createText(clip(m.kind, 12), { color = kc })
            r[3]:createText(clip(m.event, 400), { color = TOK.value, wordwrap = true })   -- #764 the whole memory
            r[4]:createText(((m.sign < 0) and "-" or "+") .. tostring(m.weight),
                            { color = kc, halign = "right" })
            -- DECAY is derived from the fact's gate category, not stored. The header says so.
            r[5]:createText(clip(m.decay, 8), { color = TOK.dim, halign = "right" })
        end
    else
        local r = mt:addRow(false, {})
        r[1]:setColSpan(5):createText(
            "No memories yet for this correspondent. They form as you talk - and the ones that"
            .. " matter outlive the conversation.", { color = TOK.dim, wordwrap = true })
    end
end

-- ---- 1h INFLUENCE -------------------------------------------------------------------------
-- #847 (GH #65) the three columns are drawn from the councils' book and the live pressure (aic_influence.lua). Until
-- 2026-10-26 this was the SPEC-420 placeholder and read nothing, while the councils sat, chose and acted - Ken: "the
-- influence tab has zero entries". It is drawn with this file's own helpers so it looks like the rest of the hub.
local function tabInfluence(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    if br and br.InfluenceDraw then
        local ok, err = pcall(br.InfluenceDraw, frame, x, y, w, h, { sectionHeader = sectionHeader, note = note, TOK = TOK,
            ascii = ascii, rowH = rowH, nextTab = nextTab, keep = hub.keepScroll })
        if ok then return end
        log("INFLUENCE draw failed: " .. tostring(err))
        note(frame, x, y + h - Helper.scaleY(140), w, "The councils' record could not be read just now.", TOK.bad)
        return
    end
    local y1 = sectionHeader(frame, x, y, w, "influence")
    notBuilt(frame, x, y1, w, "Where you watch a faction decide.", "the councils' record is not to hand")
end

-- ---- 1i INTEL -----------------------------------------------------------------------------
local function tabIntel(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    local rows = (br and br._intelMirror) or nil
    local y0 = y            -- body top: y is a cursor below, h is a height, and mixing the two
    local bottom = y0 + h   -- is how content ends up drawn off the bottom of the frame
    -- #874 counter-intelligence: persons of interest (aic_ci.lua), above the ledger
    if br and br.CiDraw then
        local okc, ny = pcall(br.CiDraw, frame, x, y, w, { sectionHeader = sectionHeader, TOK = TOK, nextTab = nextTab, ascii = ascii,
            refresh = function() hub.refresh() end })
        if okc and tonumber(ny) then y = ny elseif not okc then log("CI section FAILED: " .. tostring(ny)) end
    end
    y = sectionHeader(frame, x, y, w, "intel ledger")
    if type(rows) ~= "table" or #rows == 0 then
        notBuilt(frame, x, y, w,
                 "The ledger is empty - nothing has been learned yet.",
                 "nothing has been learned yet - survey with 'sim tradeintel', or get it out of someone")
        return
    end
    local t = frame:addTable(5, { tabOrder = nextTab(), x = x, y = y, width = w,
                                  maxVisibleHeight = math.max(Helper.scaleY(60),
                                                              bottom - y - Helper.scaleY(40)),
                                  backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 14)
    t:setColWidthPercent(2, 46)
    t:setColWidthPercent(3, 14)
    t:setColWidthPercent(4, 12)
    -- (last column left variable: reserveScrollBar needs one, #519)
    local hr = t:addRow(false, {})
    hr[1]:createText("SOURCE",     { color = TOK.label })
    hr[2]:createText("SUBJECT",    { color = TOK.label })
    hr[3]:createText("VALUE",      { color = TOK.label })
    hr[4]:createText("AGE",        { color = TOK.label, halign = "right" })
    hr[5]:createText("CONFIDENCE", { color = TOK.label, halign = "right" })
    local shown = 0
    for i = #rows, 1, -1 do
        local s = rows[i]
        if type(s) == "table" then
            local age, eff, fresh, conf = 0, 0, "?", "?"
            pcall(function() age, eff, fresh, conf = br.IntelAssess(s) end)
            -- Age and confidence share a ramp: fresh green, ageing amber, past half-life grey.
            local ramp = (eff >= 60 and TOK.good) or (eff >= 25 and TOK.npc) or TOK.dim
            local r = t:addRow(false, {})
            -- SOURCE IS COLOUR-CODED, and the important one is the red. Intel other factions
            -- hold ABOUT YOU sits in the same ledger by design, and it is the row the player most
            -- needs to spot - it is the only kind that can be used against them.
            local heldOnYou = (tostring(s.about or "") == "player")
                              or (tostring(s.k or "") == "held")
            -- live 264: a realm by its NAME, never its id ("xenon"); a sighting names the ship that saw it (aic_intel_board.lua)
            local srcName = (br.IntelClassicSource and br.IntelClassicSource(s, br.FactionName)) or tostring(s.src or s.org or "")
            srcName = clip(srcName, heldOnYou and 40 or 28)
            local srcColor = heldOnYou and TOK.bad
                             or (tostring(s.src or ""):lower():find("agent") and TOK.accent)
                             or (tostring(s.src or "") == "" and TOK.dim)
                             or TOK.good
            r[1]:createText(srcName, { color = srcColor, wordwrap = true })   -- a realm name is longer than an id
            r[2]:createText(clip(s.tt or s.ware or s.sid or "(unlabelled)", 400),   -- #764 the whole item
                            { color = (eff >= 25) and TOK.value or TOK.dim, wordwrap = true })
            -- VALUE: the payload the row is actually about. Trade rows carry a unit price; the
            -- rest carry whatever the writer recorded. Never a placeholder - a blank says
            -- "nothing recorded", which is true, where "unknown" would be a claim.
            local val = ""
            if s.up and tonumber(s.up) then
                val = tostring(math.floor(tonumber(s.up))) .. " Cr/unit"
            elseif s.val and tostring(s.val) ~= "" then val = tostring(s.val)
            elseif s.sta and tostring(s.sta) ~= "" then val = tostring(s.sta) end
            r[3]:createText(clip(val, 160), { color = (eff >= 25) and TOK.value or TOK.dim, wordwrap = true })   -- #764 wrapped, not cut
            -- TIME-WORDS (DEC-111): how long ago in game hours, as the board says it (was "31d" at game hour 43)
            r[4]:createText(((br.IntelAgo and br.IntelAgo(age)) or (tostring(age) .. " h ago")) .. "  " .. clip(fresh, 8),
                { color = ramp, halign = "right", wordwrap = true })
            r[5]:createText(tostring(math.floor(eff)) .. "%", { color = ramp, halign = "right" })
            shown = shown + 1
            if shown >= 60 then break end
        end
    end
    note(frame, x, bottom - Helper.scaleY(28), w,
         "Greyed rows are past their half-life - an NPC will still cite them, and may be wrong.",
         TOK.dim)
end

-- ---- 1i NEWS ------------------------------------------------------------------------------
-- UI-02 (#95, audit N5): OTHER has a button, so no kind of story is unreachable
local NEWS_FILTERS = { "ALL", "MILITARY", "POLITICAL", "ECONOMIC", "SOCIAL", "OTHER" }
AI_Influence = AI_Influence or {}
AI_Influence.HUB_NEWS_FILTERS = NEWS_FILTERS   -- for the gate
local function tabNews(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    local items
    local bottom = y + h        -- see tabIntel: y becomes a cursor, h stays a height
    if br then pcall(function() items = br.HubNews and br.HubNews(60) end) end

    -- Filter strip. Categories are the ones the newscast drain actually dispatches, not an
    -- invented taxonomy - HubNews maps event kinds onto exactly these.
    -- UI-02 (#95, audit N2): the active filter is drawn selected and each button counts its stories - an invisible filter once
    -- hid every peace row behind SOCIAL.
    local counts = { ALL = 0 }
    for _, it in ipairs(type(items) == "table" and items or {}) do
        counts.ALL = counts.ALL + 1
        counts[it.cat] = (counts[it.cat] or 0) + 1
    end
    local ft = frame:addTable(#NEWS_FILTERS, { tabOrder = nextTab(), x = x, y = y,
                                               width = math.floor(w * 0.74), highlightMode = "off" })
    for i = 1, #NEWS_FILTERS - 1 do ft:setColWidthPercent(i, math.floor(100 / #NEWS_FILTERS)) end
    local fr = ft:addRow(true, {})
    for i, f in ipairs(NEWS_FILTERS) do
        local on = (hub.newsFilter == f)
        fr[i]:createButton({ active = true, bgColor = on and TOK.sel or nil })
            :setText(f .. "  " .. tostring(counts[f] or 0), { halign = "center" })
        fr[i].handlers.onClick = function() hub.newsFilter = f; hub.refresh() end
    end
    y = y + Helper.scaleY(34)

    y = sectionHeader(frame, x, y, w, "galactic news")
    if type(items) ~= "table" then
        -- UI-02 (audit X5): an in-world empty line, never the system's issue numbers
        notBuilt(frame, x, y, w, "No dispatches on the wire yet.", "wars, treaties and crises are reported here as they happen")
        return
    end
    local t = frame:addTable(3, { tabOrder = nextTab(), x = x, y = y, width = w,
                                  maxVisibleHeight = math.max(Helper.scaleY(60),
                                                              bottom - y - Helper.scaleY(10)),
                                  backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 14)
    t:setColWidthPercent(2, 72)
    -- (last column left variable: reserveScrollBar needs one, #519)
    local CATCOL = { MILITARY = TOK.bad, POLITICAL = TOK.accent, ECONOMIC = TOK.good,
                     SOCIAL = TOK.npc, OTHER = TOK.label }
    local n = 0
    for _, it in ipairs(items) do
        if hub.newsFilter == "ALL" or it.cat == hub.newsFilter then
            -- UI-02 (#95, audit X3): SELECTABLE rows. The engine scrolls only a table of selectable rows; with non-selectable
            -- rows the ALL view needed 1173 px of 1096 and X4 dropped the whole table ("Table will not be displayed").
            local r = t:addRow(true, {})
            -- audit X4: the ledger stamps game HOURS; "day 59" was hour 59
            r[1]:createText(it.cat .. "\n" .. tostring(it.age or ""), { color = CATCOL[it.cat] or TOK.label, wordwrap = true })
            -- An expanded dispatch shows the whole body; a collapsed one is clipped. Without
            -- this the READ IN FULL button would toggle a flag and change nothing on screen.
            local nkey = tostring(it.head or "") .. tostring(it.day or "")
            local nfull = (hub.newsOpen == nkey)
            local long = #tostring(it.body or "") > 300
            local body = (it.body ~= "")
                and (clip(it.head, 300) .. NL   -- #764 the whole headline
                     .. (nfull and ascii(tostring(it.body)) or clip(it.body, 300)))
                or clip(it.head, 300)
            r[2]:createText(body, { color = TOK.value, wordwrap = true })
            if long then
                r[3]:createButton({ active = true }):setText(nfull and "LESS" or "READ", { halign = "center" })
                r[3].handlers.onClick = function() hub.newsOpen = (not nfull) and nkey or nil; hub.refresh() end
            else
                local who = (it.a ~= "" and it.b ~= "" and not tostring(it.head):find(it.a, 1, true)) and (it.a .. " / " .. it.b) or ""
                r[3]:createText(clip(who, 60), { color = TOK.label, halign = "right", wordwrap = true })
            end
            n = n + 1
        end
    end
    if n == 0 then
        local r = t:addRow(true, {})
        r[1]:setColSpan(3):createText("Nothing in this section yet.", { color = TOK.dim })
    end
    if hub.keepScroll then hub.keepScroll("news|" .. tostring(hub.newsFilter), t) end
end

-- ---- 1j FLEET = THE BATTLE TRACKER, PHASE 1 (#508, SPEC-503) ------------------------------
-- COMMAND: the tree of who commands whom, from an engine snapshot (aic_tracker.lua). ORDER FLOW: every
-- order set with the receipt for each step - the place a broken chain of command shows itself. Neither
-- half reads anyone's claim about what they are doing.
-- Single-line cells (clipped, never wrapped) so a row is exactly one rowH tall and the table's height is
-- known before the engine sees it. Found in game: a table of non-selectable rows does NOT scroll, so
-- maxVisibleHeight cannot shrink it - "Vertical space left (394) doesn't suffice ... Table will not be
-- displayed." The tracker therefore draws only the rows that fit and says how many it left out.
local function cellRow(t, cells, colors, widths)
    local r = t:addRow(false, {})
    for i, c in ipairs(cells) do
        r[i]:createText(clip(c, (widths and widths[i]) or 80), { color = (colors and colors[i]) or TOK.value })
    end
end

-- the last column stays variable: with every column fixed the engine cannot reserve its scrollbar space
local function colWidths(t, pcts)
    for i = 1, #pcts - 1 do t:setColWidthPercent(i, pcts[i]) end
end

-- #640 (Ken 2026-10-23): "I really just want to see the captains and be able to look at their fleets if I want to" and
-- "those tables should be scrollable amongst themselves". Each section (governors, command, enemy situation, faction
-- pictures, order flow) is its OWN table under a header that folds it, and each table scrolls by itself. Every row is
-- SELECTABLE: the engine only scrolls a table of selectable rows (found in game, #508b - a non-selectable table refused
-- to draw instead of scrolling). Officers fold too, closed by default: you see the captains, and open a fleet to look.
-- Height: what is left of the tab is shared among the OPEN sections in order, by weight; a section shorter than its
-- share hands the rest on, so nothing is cut off and the last open table takes what remains.
hub._fx = hub._fx or { sec = {}, off = {} }

local FLEET_WEIGHT = { gov = 1, deals = 1, cmd = 3, enemy = 2, facs = 2, flow = 4 }

-- #758 Ken: "the receipts get cut off, a lot of the information in this window gets cut off so the player can never see
-- the full segment of information for anything in here". Cells WRAP the whole text (bounded only against a runaway
-- string); the sections scroll, so a taller row costs nothing. `widths` is kept for callers, no longer a cut.
local function fRow(t, cells, colors, widths)
    local r = t:addRow(true, {})
    for i, c in ipairs(cells) do
        r[i]:createText(clip(c, 400), { color = (colors and colors[i]) or TOK.value, wordwrap = true })
    end
    return r
end

-- #758 pure: one flow entry's steps grouped - consecutive steps with the same verb and the same outcome are ONE row
-- ("steps 1-24 patrol (24 ships: WXJ-374, ...)"), in crew language (InWorld), never "ORDERSET step 1 verb=patrol REJECTED"
local function flowGroups(steps, inworld)
    local out = {}
    for i, st in ipairs(steps or {}) do
        local verb = tostring(st.step or ""):match("^step %d+ ([%w_]+)") or tostring(st.step or "")
        local ship = tostring(st.step or ""):match(" to (%u%u%u%-%d%d%d)")
        local why = tostring(st.why or "")
        if inworld and why ~= "" then why = inworld("AIC " .. why) end
        why = why:gsub("^%s*step %d+%s*", "")
        local key = tostring(st.status) .. "|" .. tostring(st.ended or "") .. "|" .. verb .. "|" .. why:gsub("%u%u%u%-%d%d%d", "#")
        local g = out[#out]
        if g and g.key == key then
            g.last = i
            if ship then g.ships[#g.ships + 1] = ship end
        else
            out[#out + 1] = { key = key, first = i, last = i, verb = verb, ships = ship and { ship } or {}, status = st.status,
                              ended = st.ended, why = why, step = st.step }
        end
    end
    return out
end
AI_Influence = AI_Influence or {}
AI_Influence.HubFlowGroups = flowGroups   -- for the gate

-- a header that folds its section: returns the y after it, and whether the section is open
local function fHeader(frame, x, y, w, key, text)
    local open = hub._fx.sec[key] ~= false
    local t = frame:addTable(1, { tabOrder = nextTab(), x = x, y = y, width = w, backgroundID = "solid", backgroundColor = TOK.header })
    local r = t:addRow(true, {})
    r[1]:createButton({ active = true, bgColor = TOK.header }):setText((open and "[-]  " or "[+]  ") .. string.upper(ascii(text)),
        { halign = "left", color = TOK.heading, fontsize = font(11) })
    r[1].handlers.onClick = function() hub._fx.sec[key] = not open; hub.refresh() end
    return y + rowH(1) + Helper.scaleY(12), open
end

local function tabFleet(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    local snap = br and br._tracker
    if br and br.TrackerRequest and (not snap) and not br._trackerAsked then pcall(br.TrackerRequest) end
    local bottom = y + h
    local gap = Helper.scaleY(10)

    -- what each section will show (built first, so the space can be shared before anything is drawn)
    local secs = {}
    local rows = (snap and br.TrackerRows) and br.TrackerRows(snap) or {}
    local nOff, nIdle = 0, 0
    for _, r in ipairs(rows) do
        if r.kind == "officer" then nOff = nOff + 1 elseif r.data.idle then nIdle = nIdle + 1 end
    end
    local seen = (snap and snap.hostiles) or {}
    local told = (br and br.TrackerReported) and br.TrackerReported(br._intelMirror, 4) or {}
    -- FACTION PICTURES (debug): Ken 2026-11-04 (DEC-8) it lives on DEBUG; here only when SETTINGS > OTHER > INTERFACE "Faction pictures
    -- shown on" is FLEET. One source for both pages: aic_debug_board.lua A.DebugFacPicLive (faction names, IntelText, IntelVia, h old)
    local picRows = {}
    if br and br.DebugFacPicsOnFleet and br.DebugFacPicsOnFleet() and br.DebugFacPicLive then
        pcall(function() picRows = br.DebugFacPicLive() or {} end)
    end
    local flow = (br and br._flow) or {}
    local nSteps = 0
    for _, e in ipairs(flow) do nSteps = nSteps + #e.steps end
    if snap and snap.governors and #snap.governors > 0 then secs[#secs + 1] = { key = "gov", title = "governors - " .. #snap.governors } end
    -- #661 SPEC-625 6c.4: cargo you bought, while it is still on its way (collected by you, or delivered by them)
    if br and br.NegDealsRequest then pcall(br.NegDealsRequest) end
    local deals = (br and br._negDeals) or {}
    if #deals > 0 then secs[#secs + 1] = { key = "deals", title = "open deals - cargo on its way (" .. #deals .. ")" } end
    local cmdTitle = "command - " .. nOff .. " officer(s)" .. (nIdle > 0 and (", " .. nIdle .. " ship(s) idle") or "")
    if br and br.TrackerCommandCounts and br.TrackerCommandTitle then cmdTitle = br.TrackerCommandTitle(br.TrackerCommandCounts(rows)) end   -- GH #120
    secs[#secs + 1] = { key = "cmd", title = cmdTitle }
    secs[#secs + 1] = { key = "enemy", title = "enemy situation - what we know, or think we know" .. ((#seen + #told > 0) and (" (" .. (#seen + #told) .. ")") or "") }
    if #picRows > 0 then secs[#secs + 1] = { key = "facs", title = "faction pictures (debug) - what each ai faction knows (" .. #picRows .. ")" } end   -- #883 Ken: a debug view, not gameplay
    secs[#secs + 1] = { key = "flow", title = "order flow - what was said, and what the engine did" .. ((nSteps > 0) and (" (" .. nSteps .. " steps)") or "") }

    -- the space the open tables share
    local headerH = rowH(1) + Helper.scaleY(12)
    local free = h - #secs * headerH
    local weightLeft = 0
    for _, sc in ipairs(secs) do if hub._fx.sec[sc.key] ~= false then weightLeft = weightLeft + FLEET_WEIGHT[sc.key] end end

    local function body(key, cols, widths)
        local share = math.floor(free * FLEET_WEIGHT[key] / math.max(1, weightLeft)) - gap
        local t = frame:addTable(cols, { tabOrder = nextTab(), x = x, y = y, width = w,
                                         maxVisibleHeight = math.max(Helper.scaleY(60), share),
                                         backgroundID = "solid", backgroundColor = TOK.panel })
        colWidths(t, widths)
        return t, share
    end
    local function done(key, t, share)
        local okH, fh = pcall(function() return t:getFullHeight() end)
        local used = math.min((okH and tonumber(fh)) or share, share)
        y = y + used + gap
        free = free - used - gap
        weightLeft = weightLeft - FLEET_WEIGHT[key]
    end

    for _, sc in ipairs(secs) do
        local open
        y, open = fHeader(frame, x, y, w, sc.key, sc.title)
        if open then
            if sc.key == "gov" then
                -- ---- GOVERNORS (#530): who holds which sectors, on whose mandate
                local t, share = body("gov", 3, { 30, 25, 45 })
                for _, g in ipairs(snap.governors) do
                    local gl = AI_Influence._govLast and AI_Influence._govLast[g.id]   -- #531/#535 his last review
                    local gtx = (gl and gl.say ~= "") and ("last review: " .. gl.say .. " (" .. gl.n .. " order" .. (gl.n == 1 and "" or "s") .. ")")
                        or ((g.last or "") ~= "" and ("last review: " .. g.last)) or g.text
                    if (g.assets or 0) > 0 then gtx = g.assets .. " ship" .. (g.assets == 1 and "" or "s") .. " granted - " .. gtx end
                    if (g.kills or 0) + (g.losses or 0) > 0 then gtx = g.kills .. " kills / " .. g.losses .. " lost - " .. gtx end   -- #538
                    fRow(t, { ((g.who ~= "") and g.who or "governor") .. " - " .. g.station, g.sectors, gtx }, { TOK.good, TOK.npc, TOK.label }, { 50, 50, 110 })
                end
                done("gov", t, share)
            elseif sc.key == "deals" then
                local t, share = body("deals", 4, { 30, 26, 20, 24 })
                fRow(t, { "CARGO", "FROM / TO", "CARRIED BY", "HOW FAR" }, { TOK.label, TOK.label, TOK.label, TOK.label })
                for _, d in ipairs(deals) do
                    local w = br.NegDealWords(d)
                    fRow(t, { w.what, w.where, w.who, w.state }, { TOK.value, TOK.label, TOK.npc, w.good and TOK.good or TOK.value }, { 60, 60, 40, 70 })
                end
                done("deals", t, share)
            elseif sc.key == "cmd" then
                -- ---- COMMAND: captains first; open one to see its fleet (sub-officers fold the same way)
                local t, share = body("cmd", 4, { 30, 20, 26, 24 })
                if #rows == 0 then
                    fRow(t, { snap and "No officer commands ships yet. Promote a captain and give them a squadron." or "The first fleet report is on its way.", "", "", "" }, { TOK.dim }, { 120 })
                else
                    fRow(t, { "UNIT", "OFFICER / RANK", "MANDATE", "ACTIVITY" }, { TOK.label, TOK.label, TOK.label, TOK.label })
                    local hideBelow = nil   -- depth of a closed officer: deeper rows are inside his fleet
                    for ri, r in ipairs(rows) do
                        if not (hideBelow and r.depth > hideBelow) then
                            hideBelow = nil
                            local d = r.data
                            local pad = string.rep("    ", r.depth)
                            if r.kind == "officer" then
                                local under, idle, subOff = 0, 0, 0
                                for k = ri + 1, #rows do
                                    if rows[k].depth <= r.depth then break end
                                    under = under + 1
                                    if rows[k].kind ~= "officer" and rows[k].data.idle then idle = idle + 1 end
                                    if rows[k].kind == "officer" then subOff = subOff + 1 end   -- GH #120 the officers inside a folded fleet
                                end
                                local isOpen = hub._fx.off[d.id] == true
                                local rank = br.TrackerRank and br.TrackerRank(d.seed) or nil
                                local phase = br.ActivePhase and br._planSeen and br.ActivePhase(br._planSeen[d.id] or "") or nil
                                local mand = "-"
                                if d.state ~= "" then
                                    mand = d.state .. ((d.from ~= "") and (" from " .. ((d.from == "player") and "you" or d.from)) or "")
                                        .. ((d.rto ~= "") and (" > reports to " .. ((d.rto == "player") and "you" or d.rto)) or "")
                                end
                                if phase then mand = mand .. "  phase " .. phase end
                                if d.plan and d.state == "" then mand = "plan held" .. (phase and ("  phase " .. phase) or "") end
                                local _opn = br.OpNameIn and br._planSeen and br.OpNameIn(br._planSeen[d.id] or "")   -- #755
                                if _opn then mand = _opn .. "  " .. mand end
                                local rr = t:addRow(true, {})
                                rr[1]:createButton({ active = under > 0, mouseOverText = (under > 0) and (isOpen and "Close this fleet" or "Open this fleet") or nil })
                                    :setText(clip(pad .. ((under > 0) and (isOpen and "[-] " or "[+] ") or "    ") .. d.name .. " " .. d.id
                                        .. ((under > 0) and (" (" .. under .. ((not isOpen and subOff > 0) and (", " .. subOff .. ((subOff == 1) and " officer" or " officers") .. " inside") or "") .. ")") or ""), 60),
                                        { halign = "left", color = TOK.good })
                                rr[1].handlers.onClick = function() hub._fx.off[d.id] = (not isOpen) or nil; hub.refresh() end
                                rr[2]:createText(clip((d.pilot ~= "" and d.pilot or "-") .. (rank and (" / " .. rank) or "")
                                    .. (d.billet and ("  -  " .. d.billet .. (d.acting and " (acting)" or "")) or ""), 400), { color = TOK.value, wordwrap = true })   -- #693 the corps billet
                                -- #753 an officer with an operation can be TRACKED: one Mission Manager entry, its objective his ship
                                if d.plan or d.state == "active" then
                                    local tracked = (br._opTracked == d.id)
                                    rr[3]:createButton({ active = true, bgColor = tracked and TOK.sel or nil,
                                                         mouseOverText = ascii(mand) .. " - " .. (tracked and "stop tracking this operation" or "track this operation in the Mission Manager") })
                                        :setText(clip(mand, 40), { halign = "left", color = (d.state == "active") and TOK.npc or TOK.dim })
                                        :setText2(tracked and "TRACKED" or "track", { halign = "right", color = tracked and TOK.good or TOK.dim })
                                    rr[3].handlers.onClick = function()
                                        pcall(function() AddUITriggeredEvent("ai_influence", "track_op", { cmdid = d.id, on = tracked and 0 or 1,
                                            brief = br.PlanBriefing and br.PlanBriefing(br._planSeen and br._planSeen[d.id] or "") or "",
                                            title = (br.OpNameIn and br.OpNameIn(br._planSeen and br._planSeen[d.id] or "")) and ("Operation " .. br.OpNameIn(br._planSeen[d.id])) or "" }) end)
                                        br._opTracked = (not tracked) and d.id or nil
                                        hub.refresh()
                                    end
                                else
                                    rr[3]:createText(clip(mand, 50), { color = (d.state == "active") and TOK.npc or TOK.dim })
                                end
                                rr[4]:createText(clip(d.order .. (d.hull < 100 and ("  hull " .. math.floor(d.hull + 0.5) .. "%") or "")
                                    .. ((not isOpen and idle > 0) and ("  (" .. idle .. " idle)") or ""), 400), { color = TOK.value, wordwrap = true })
                                if not isOpen then hideBelow = r.depth end
                            else
                                fRow(t, { pad .. d.name .. " " .. d.id, d.role, "",
                                          d.order .. (d.idle and "  IDLE" or "") .. (d.hull < 100 and ("  hull " .. math.floor(d.hull + 0.5) .. "%") or "") },
                                     { TOK.label, TOK.dim, TOK.dim, d.idle and TOK.bad or TOK.value }, { 50, 50, 50, 60 })
                            end
                        end
                    end
                end
                done("cmd", t, share)
            elseif sc.key == "enemy" then
                -- ---- ENEMY SITUATION (#517, SPEC-503 Phase 2): what we SEE and what we have been TOLD - never engine truth we do not hold
                local t, share = body("enemy", 4, { 22, 40, 14, 24 })
                if #seen == 0 and #told == 0 then
                    fRow(t, { "No hostile contact near any of your officers, and no military intelligence on file.", "", "", "" }, { TOK.dim }, { 120 })
                else
                    fRow(t, { "CONTACT", "WHAT", "WHERE", "KNOWN BY" }, { TOK.label, TOK.label, TOK.label, TOK.label })
                    for _, c in ipairs(seen) do
                        -- #532 a governor watches sectors, an officer his surroundings; a lost contact is LAST SEEN, dimmed
                        local who = (tostring(c.cmdr):find("^governor") or tostring(c.cmdr):find("^recon")) and tostring(c.cmdr) or ("near " .. tostring(c.cmdr))
                        local live = (c.live ~= false)
                        fRow(t, { who,
                                  c.n .. " hostile (" .. c.s .. " light, " .. c.m .. " medium, " .. c.l .. " heavy) - " .. (live and "nearest " or "last ")
                                  .. c.nearest .. " (" .. c.fac .. ")" .. ((c.km or 0) > 0 and (" " .. string.format("%.1f", c.km) .. " km") or ""),
                                  c.sector, live and "seen now - sensor contact" or ("last seen " .. math.floor((c.age or 0) / 60 + 0.5) .. " min ago") },
                             { live and TOK.bad or TOK.dim, live and TOK.value or TOK.dim, TOK.label, live and TOK.good or TOK.dim }, { 30, 90, 24, 30 })
                    end
                    for _, s in ipairs(told) do
                        local age, eff, fresh, conf = 0, 0, "?", "?"
                        pcall(function() age, eff, fresh, conf = br.IntelAssess(s) end)
                        -- #557 provenance: HOW we know it (agent / bribe / coerced / observed / told), then whose, fresh, confidence
                        local prov = (br.IntelProvenance and br.IntelProvenance(s)) or "reported"
                        fRow(t, { "reported", tostring(s.tt or ""), "", prov .. " (" .. tostring(s.src or "?") .. ") - " .. fresh .. ", " .. conf },
                             { TOK.npc, TOK.value, TOK.label, (eff >= 45) and TOK.good or TOK.dim }, { 30, 90, 24, 50 })
                    end
                end
                done("enemy", t, share)
            elseif sc.key == "facs" then
                -- ---- FACTION PICTURES (#537, SPEC-503 Phase 3): what each AI faction's own record holds
                local t, share = body("facs", 4, { 20, 42, 14, 24 })
                fRow(t, { "FACTION", "KNOWS", "WHERE", "SOURCE" }, { TOK.label, TOK.label, TOK.label, TOK.label })
                for _, r in ipairs(picRows) do
                    fRow(t, { r.name, r.knows, r.where, r.source }, { TOK.npc, TOK.value, TOK.label, (r.tone == "good") and TOK.good or TOK.dim }, { 30, 90, 24, 50 })
                end
                done("facs", t, share)
            elseif sc.key == "flow" then
                -- ---- ORDER FLOW: every step, in its own scroll (no more "N older step(s)" cut-off)
                local t, share = body("flow", 4, { 18, 30, 24, 28 })
                if #flow == 0 then
                    fRow(t, { "Each order set appears here step by step: accepted, refused with the reason, or failed.", "", "", "" }, { TOK.dim }, { 120 })
                else
                    fRow(t, { "SOURCE", "WHAT WAS SAID", "STEP", "RECEIPT" }, { TOK.label, TOK.label, TOK.label, TOK.label })
                    local drawn = 0
                    local SAY = { ACCEPTED = "DONE", REFUSED = "NOT DONE", FAILED = "FAILED" }
                    for _, e in ipairs(flow) do
                        for gi, g in ipairs(flowGroups(e.steps, br.InWorld)) do
                            if drawn < 300 then   -- a bound for the engine, not the player: 300 rows is many hours of play
                                drawn = drawn + 1
                                local col = (g.status == "ACCEPTED") and TOK.good or ((g.status == "REFUSED") and TOK.bad or TOK.npc)
                                if g.ended then col = (g.ended == "FINISHED") and TOK.good or TOK.npc end   -- #509 how it ended
                                local n = g.last - g.first + 1
                                local stepTxt = (n > 1) and ("steps " .. g.first .. "-" .. g.last .. " " .. g.verb .. " (" .. n .. " ships"
                                    .. ((#g.ships > 0) and (": " .. table.concat(g.ships, ", ")) or "") .. ")") or tostring(g.step)
                                if n == 1 and br.InWorld then stepTxt = br.InWorld(stepTxt) end
                                fRow(t, { (gi == 1) and (e.src .. " " .. e.cmdid) or "", (gi == 1) and ((e.words ~= "") and ('"' .. e.words .. '"') or "(from the save - said before this session)") or "",
                                          stepTxt, (SAY[g.status] or tostring(g.status)) .. (g.ended and (" > " .. g.ended) or "") .. ((g.why ~= "") and (" - " .. g.why) or "") },
                                     { TOK.npc, TOK.value, TOK.accent, col })
                            end
                        end
                    end
                end
                done("flow", t, share)
            end
        end
    end
end

-- ---- 1k DOCTRINE (#597) ------------------------------------------------------------------
-- Ken 2026-10-22: show the ranks and their responsibilities "so the player can see and understand how they want to
-- promote their officers without having to use Google", and "a blank smesc op order with instructions ... so the
-- player with zero knowledge of this stuff can read it in game and subsequently issue their own op orders".
-- The ranks come from aic_rank.lua's RANKS - the same table the rank gate enforces - so this page cannot drift.
local function tabDoctrine(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    local bottom = y + h
    local ranks, fm
    if br then
        pcall(function() ranks = br.DoctrineTable and select(1, br.DoctrineTable()) end)
        fm = br.FIELD_MANUAL
    end
    if type(ranks) ~= "table" or type(fm) ~= "table" then
        notBuilt(frame, x, y, w, "The field manual is unavailable.", "the rank module did not finish loading - reload the UI")
        return
    end
    -- #597c TWO PAGES. Live: the whole manual in one table needed 1378 px of min height with 1170 left, and X4 does
    -- not scroll it - it SKIPS the table ("Vertical space left ... Table will not be displayed"): a blank tab.
    local pages = { "RANKS", "OFFICES OF STATE", "HONOURS AND AWARDS", "OPERATION ORDER", "OUR DOCTRINE", "THE CODE" }   -- CLAUDE GB3 the second door   -- #598 S1 our doctrine; #728 honours; #887 the Code
    hub.docPage = hub.docPage or "RANKS"
    local pt = frame:addTable(#pages, { tabOrder = nextTab(), x = x, y = y, width = math.floor(w * 0.75), highlightMode = "off" })
    for i = 1, #pages - 1 do pt:setColWidthPercent(i, math.floor(100 / #pages)) end
    -- (last column left variable: reserveScrollBar needs one, #519)
    local prow = pt:addRow(true, {})
    for i, pg in ipairs(pages) do
        prow[i]:createButton({ active = true, bgColor = (hub.docPage == pg) and TOK.accent or nil }):setText(pg, { halign = "center" })
        prow[i].handlers.onClick = function() hub.docPage = pg; hub.refresh() end
    end
    y = y + Helper.scaleY(34)

    -- CLAUDE GB3: OFFICES OF STATE beside RANKS (spec 5.12, the second door; aic_offices_refui.lua draws it from A.OfficeWarrant)
    if hub.docPage == "OFFICES OF STATE" then
        if br.OfficesRefPageDraw then br.OfficesRefPageDraw(frame, x, y, w, bottom - y)
        else notBuilt(frame, x, y, w, "The offices of state are not to hand.", "the reference did not finish loading - reload the interface") end
        return
    end
    -- #887 THE CODE: the Code of Service Discipline, to read (aic_law_ui.lua draws it; reading or citing it changes nothing)
    if hub.docPage == "THE CODE" then
        if br.LawReaderDraw then br.LawReaderDraw(frame, x, y, w, bottom - y)
        else notBuilt(frame, x, y, w, "The Code of Service Discipline is not to hand.", "the Code did not finish loading - reload the interface") end
        return
    end

    -- UI-27 slice 3: OUR DOCTRINE as the approved Doctrine canvas board draws it (aic_doctrine_boardui.lua) - each tenet with its
    -- record and whether it binds, the boards of inquiry, the recommendations, the last officer's lessons; ADD / REMOVE / ACCEPT /
    -- REJECT as below. "Doctrine screen" CLASSIC keeps the page below; a board that fails to draw falls back to it for the session.
    if hub.docPage == "OUR DOCTRINE" and br.DoctrineOursBoardDraw and not hub.docOursFailed
       and not (type(br.DOCB) == "table" and tonumber(br.DOCB.look) == 2) then
        local ok, e = pcall(br.DoctrineOursBoardDraw, frame, x, y, w, bottom - y)
        if ok then return end
        hub.docOursFailed = tostring(e)
        if DebugError then DebugError("[AICHAT][HUB] OUR DOCTRINE board FAILED, the classic page from now on: " .. tostring(e)) end
    end
    -- #598 SPEC-598 S1 OUR DOCTRINE: the player writes the fleet's doctrine; every officer of theirs receives it
    if hub.docPage == "OUR DOCTRINE" then
        if br.DocHydrate then pcall(br.DocHydrate) end
        local cfg = br.DOC_CFG or {}
        local docs = (br._docs and br._docs.player) or {}
        y = note(frame, x, y, w, "YOUR FLEET'S DOCTRINE - how you want your officers to fight, move and keep supplied. Every officer"
            .. " of yours reads it as standing guidance; your direct orders always come first. One sentence per tenet."
            .. " Start a tenet with combat:, offensive:, defensive:, supply:, extraction:, construction: or recon: to file it under that branch;"
            .. " anything else is command doctrine every officer hears."
            .. (cfg.enabled == false and " DOCTRINE DOCUMENTS ARE OFF in SETTINGS - officers are not reading this." or ""),
            cfg.enabled == false and TOK.bad or TOK.label)
        local et = frame:addTable(4, { tabOrder = nextTab(), x = x, y = y, width = w, highlightMode = "off" })
        et:setColWidthPercent(1, 70)
        et:setColWidthPercent(2, 12)
        et:setColWidthPercent(3, 12)
        local er = et:addRow(true, {})
        er[1]:createEditBox({ height = Helper.standardButtonHeight, defaultText = "Type a tenet, e.g. engagement: never chase raiders out of our sectors",
                              maxChars = 200, selectTextOnActivation = true })
        er[1].handlers.onTextChanged = function(_, text, tc) if text ~= nil then hub.docDraft = text end end   -- 898: X4 passes no third argument
        er[1].handlers.onEditBoxDeactivated = function(_, text, tc, conf)
            if tc and text ~= nil then hub.docDraft = text end
            if conf and br.PlayerDoctrineAdd then
                local ok, why = br.PlayerDoctrineAdd(hub.docDraft)
                hub.docMsg = ok and nil or why
                if ok then hub.docDraft = nil end
                hub.refresh()
            end
        end
        er[2]:createButton({ active = true }):setText("ADD", { halign = "center" })
        er[2].handlers.onClick = function()
            if br.PlayerDoctrineAdd then
                local ok, why = br.PlayerDoctrineAdd(hub.docDraft)
                hub.docMsg = ok and nil or why
                if ok then hub.docDraft = nil end
            end
            hub.refresh()
        end
        er[3]:createText(#docs .. " / " .. tostring(br.DOC_MAX or 12), { color = TOK.dim, halign = "center" })
        y = y + Helper.scaleY(34)
        if hub.docMsg then
            y = note(frame, x, y, w, "Not added: " .. tostring(hub.docMsg), TOK.bad)
        end
        -- #600 SPEC-598 S3: what your officers recommend after their battles - yours to accept or reject
        local recs = (br._docs and br._docs.recs) or {}
        if #recs > 0 then
            local rt = frame:addTable(4, { tabOrder = nextTab(), x = x, y = y, width = w,
                                           backgroundID = "solid", backgroundColor = TOK.panel })
            rt:setColWidthPercent(1, 72)
            rt:setColWidthPercent(2, 13)
            rt:setColWidthPercent(3, 13)
            for i, r in ipairs(recs) do
                local row = rt:addRow(true, {})
                local what = (r.change == "add") and ("ADD \"" .. tostring(r.text) .. "\"")
                    or (r.change == "drop") and ("DROP \"" .. tostring(r.was) .. "\"")
                    or ("REVISE \"" .. tostring(r.was) .. "\" TO \"" .. tostring(r.text) .. "\"")
                row[1]:createText(ascii(tostring(r.by) .. " recommends: " .. what .. " - because " .. tostring(r.because)), { color = TOK.npc, wordwrap = true })
                row[2]:createButton({ active = true }):setText("ACCEPT", { halign = "center" })
                row[2].handlers.onClick = function() if br.DocRecAccept then br.DocRecAccept(i) end; hub.refresh() end
                row[3]:createButton({ active = true }):setText("REJECT", { halign = "center" })
                row[3].handlers.onClick = function() if br.DocRecReject then br.DocRecReject(i) end; hub.refresh() end
            end
            y = y + Helper.scaleY(40) * #recs + Helper.scaleY(6)
        end
        local lt = frame:addTable(3, { tabOrder = nextTab(), x = x, y = y, width = w,
                                       maxVisibleHeight = math.max(Helper.scaleY(60), bottom - y - Helper.scaleY(10)),
                                       backgroundID = "solid", backgroundColor = TOK.panel })
        lt:setColWidthPercent(1, 16)
        lt:setColWidthPercent(2, 70)
        -- (last column left variable: reserveScrollBar needs one, #519)
        if #docs == 0 then
            local r = lt:addRow(false, {})
            r[1]:setColSpan(3):createText("No doctrine written yet. Your officers fight by their training and their own lessons.", { color = TOK.dim })
        end
        -- #601 SPEC-598 S4: the officer you last spoke with - HIS own lessons and how each has served him
        local oc = br._lastCard
        if type(oc) == "table" and type(oc.doctrine) == "table" and #oc.doctrine > 0 then
            local r0 = lt:addRow(false, {})
            r0[1]:setColSpan(3):createText(ascii("THE DOCTRINE OF " .. string.upper(tostring(oc.name or br._lastCtx and br._lastCtx.target or "YOUR LAST OFFICER"))
                .. (br.DOC_CFG and br.DOC_CFG.officerOwn == false and " (set aside - officers' own doctrine is OFF)" or "")), { color = TOK.npc })
            for _, d in ipairs(oc.doctrine) do
                local r = lt:addRow(false, {})
                local w0, l0 = tonumber(d.w) or 0, tonumber(d.l) or 0
                r[1]:createText(ascii(string.upper(tostring(d.s or "lesson"))), { color = TOK.npc })
                r[2]:setColSpan(2):createText(ascii(tostring(d.t)) .. "  [" .. w0 .. " won, " .. l0 .. " lost]"
                    .. (d.was and ("  (revised from: " .. ascii(tostring(d.was)) .. ")") or "") .. (d.q and "  - IN QUESTION" or ""),
                    { color = TOK.label, wordwrap = true })
            end
            local rs = lt:addRow(false, {})
            rs[1]:setColSpan(3):createText(ascii("YOUR DOCTRINE"), { color = TOK.accent })
        end
        for i, d in ipairs(docs) do
            local r = lt:addRow(true, {})
            r[1]:createText(ascii(string.upper(tostring(d.scope or "general"))), { color = TOK.accent })
            local w0, l0 = tonumber(d.w) or 0, tonumber(d.l) or 0
            r[2]:createText(ascii(tostring(d.t)) .. ((w0 + l0 > 0) and ("  [" .. w0 .. " won, " .. l0 .. " lost]") or ""),
                            { color = TOK.value, wordwrap = true })
            r[3]:createButton({ active = true }):setText("REMOVE", { halign = "center" })
            r[3].handlers.onClick = function() if br.PlayerDoctrineRemove then br.PlayerDoctrineRemove(i) end; hub.refresh() end
        end
        return
    end
    -- #746 HONOURS AND AWARDS, redesigned to Ken's concept: a filter row (category, search), then one table - the ribbon,
    -- the name, what it is for, and how many of your officers hold it - under section headings. A row opens to show how it
    -- is earned, who awards it, whether the Fleet awards it yet, and who holds it. Three tables on the page (21-a-frame budget).
    -- UI-CANVAS-7 (Ken approved 2026-11-04): RANKS as the RANKS canvas draws it (aic_ranks_boardui.lua) - the ladder with
    -- who holds each rank, one rank in full, how promotion works. "Doctrine screen" CLASSIC keeps the folding guide below;
    -- a board that fails to draw falls back to it for the rest of the session.
    if hub.docPage == "RANKS" and br.DoctrineRanksBoardDraw and not hub.docRanksFailed
       and not (type(br.DOCB) == "table" and tonumber(br.DOCB.look) == 2) then
        local ok, e = pcall(br.DoctrineRanksBoardDraw, frame, x, y, w, bottom - y)
        if ok then return end
        hub.docRanksFailed = tostring(e)
        if DebugError then DebugError("[AICHAT][HUB] RANKS board FAILED, the classic guide from now on: " .. tostring(e)) end
    end
    -- UI-27 the DOCTRINE board, slice 1: HONOURS AND AWARDS as the approved canvas draws it (aic_doctrine_boardui.lua) - the honours
    -- by family and one honour with its holders and their deeds. SETTINGS > OTHER > INTERFACE "Doctrine screen" CLASSIC keeps the
    -- guide below; a board that fails to draw falls back to it for the rest of the session.
    if hub.docPage == "HONOURS AND AWARDS" and br.DoctrineHonoursBoardDraw and not hub.docBoardFailed
       and not (type(br.DOCB) == "table" and tonumber(br.DOCB.look) == 2) then
        local ok, e = pcall(br.DoctrineHonoursBoardDraw, frame, x, y, w, bottom - y)
        if ok then return end
        hub.docBoardFailed = tostring(e)
        if DebugError then DebugError("[AICHAT][HUB] DOCTRINE board FAILED, the classic guide from now on: " .. tostring(e)) end
    end
    -- UI-27 slice 2 (UI-CANVAS-6, Ken approved 2026-11-03): OPERATION ORDER as the canvas draws it - each line with its guidance
    -- beside its box, YOUR ORDER beside the sheet, the three references under it. The same draft (hub.opDraft) as the classic
    -- page below, which "Doctrine screen" CLASSIC keeps; a board that fails to draw falls back to it for the session.
    if hub.docPage == "OPERATION ORDER" and br.DoctrineOrderBoardDraw and not hub.docOrderFailed
       and not (type(br.DOCB) == "table" and tonumber(br.DOCB.look) == 2) then
        local ok, e = pcall(br.DoctrineOrderBoardDraw, frame, x, y, w, bottom - y)
        if ok then return end
        hub.docOrderFailed = tostring(e)
        if DebugError then DebugError("[AICHAT][HUB] OPERATION ORDER board FAILED, the classic page from now on: " .. tostring(e)) end
    end
    if hub.docPage == "HONOURS AND AWARDS" then
        if type(br._honours) ~= "table" and br.HonoursEnsure then pcall(br.HonoursEnsure, function() hub.refresh() end) end
        local guide = (br.HonoursGuide and br.HonoursGuide()) or {}
        hub.honCat = hub.honCat or "all"
        hub.honOpen = hub.honOpen or {}
        local cats = { { "all", "ALL" }, { "personal", "PERSONAL" }, { "campaign", "CAMPAIGN & SERVICE" }, { "insignia", "INSIGNIA" } }
        local ft = frame:addTable(6, { tabOrder = nextTab(), x = x, y = y, width = w, highlightMode = "off" })
        ft:setColWidthPercent(1, 30)
        for c = 2, 5 do ft:setColWidthPercent(c, 13) end
        local fr = ft:addRow(true, {})
        fr[1]:createText("HONOURS & AWARDS   /   FLEET PERSONNEL", { color = TOK.accent, fontsize = 13 })
        for i, c in ipairs(cats) do
            fr[i + 1]:createButton({ active = true, bgColor = (hub.honCat == c[1]) and TOK.accent or nil }):setText(c[2], { halign = "center" })
            fr[i + 1].handlers.onClick = function() hub.honCat = c[1]; hub.refresh() end
        end
        fr[6]:createEditBox({ height = Helper.standardButtonHeight, defaultText = (hub.honQ and hub.honQ ~= "") and hub.honQ or "Search awards...",
                              maxChars = 40, selectTextOnActivation = true })
        fr[6].handlers.onTextChanged = function(_, text) if text ~= nil then hub.honQ = text end end
        fr[6].handlers.onEditBoxDeactivated = function(_, text)
            if text ~= nil then hub.honQ = (text == "Search awards...") and "" or text end
            hub.refresh()
        end
        y = y + Helper.scaleY(36)
        local ht = frame:addTable(4, { tabOrder = nextTab(), x = x, y = y, width = w,
                                       maxVisibleHeight = math.max(Helper.scaleY(60), bottom - y - Helper.scaleY(10)),
                                       backgroundID = "solid", backgroundColor = TOK.panel })
        ht:setColWidthPercent(1, 11)
        ht:setColWidthPercent(2, 25)
        ht:setColWidthPercent(4, 13)
        -- (column 3 left variable: reserveScrollBar needs one, #519)
        local hr = ht:addRow(false, {})
        hr[1]:setColSpan(2):createText("HONOUR / AWARD", { color = TOK.label })
        hr[3]:createText("WHAT IT IS FOR", { color = TOK.label })
        hr[4]:createText("FLEET RECIPIENTS", { color = TOK.label, halign = "right" })
        local q = tostring(hub.honQ or ""):lower()
        local function nameOf(tok)
            local e = br._rankRegistry and br._rankRegistry[tok]
            if e and e.n and e.n ~= "" then return e.n end
            for _, o in ipairs(br._corpsOfficers or {}) do if o.token == tok then return o.name end end
            return nil
        end
        local sections = { { "personal", "PERSONAL DECORATIONS" }, { "campaign", "CAMPAIGN & SERVICE" }, { "insignia", "QUALIFICATION INSIGNIA" } }
        local shown = 0
        for _, sec in ipairs(sections) do
            if hub.honCat == "all" or hub.honCat == sec[1] then
                local rows = {}
                for _, g in ipairs(guide) do
                    if g.group == sec[1] and (q == "" or g.name:lower():find(q, 1, true) or tostring(g.f):lower():find(q, 1, true)) then rows[#rows + 1] = g end
                end
                if #rows > 0 then
                    local sr = ht:addRow(false, { bgColor = TOK.btn })
                    sr[1]:setColSpan(4):createText(sec[2], { color = TOK.accent })
                    for _, g in ipairs(rows) do
                        shown = shown + 1
                        local n, names = 0, {}
                        if br.HonoursFleetHolders then n, names = br.HonoursFleetHolders(g.code, nil, nameOf) end
                        local open = hub.honOpen[g.code] == true
                        local r = ht:addRow(true, {})
                        r[1]:createIcon("aic_ribbon_" .. g.code, { scaling = false, width = Helper.scaleX(84), height = Helper.scaleY(21) })
                        r[2]:createButton({ active = true, bgColor = open and TOK.sel or nil })
                            :setText(ascii(g.name), { halign = "left", color = TOK.value })
                            :setText2(open and "v" or ">", { halign = "right", color = TOK.dim })
                        r[2].handlers.onClick = function() hub.honOpen[g.code] = not open; hub.refresh() end
                        r[3]:createText(ascii(g.f), { color = TOK.label, wordwrap = true })
                        r[4]:createText(g.live and tostring(n) or "-", { color = (g.live and n > 0) and TOK.value or TOK.dim, halign = "right" })
                        if open then
                            local function line(label, text, col)
                                local lr = ht:addRow(false, {})
                                lr[2]:createText(ascii(label), { color = TOK.accent, halign = "right" })
                                lr[3]:setColSpan(2):createText(ascii(text), { color = col or TOK.label, wordwrap = true })
                            end
                            line("How it is earned", g.req, TOK.value)
                            if g.grades then line("Grades", g.grades) end
                            line("Awarded by", g.by)
                            line("Status", g.live and "Awarded by the Fleet today." or "NOT YET AWARDED - the Fleet does not yet track the deed that earns it.",
                                 g.live and TOK.good or TOK.dim)
                            line("Held by", (#names > 0) and table.concat(names, ", ")
                                or ((n > 0) and (n .. " officer(s)") or "No officer of yours holds it yet."))
                        end
                    end
                end
            end
        end
        if shown == 0 then
            local er = ht:addRow(false, {})
            er[1]:setColSpan(4):createText("No honour matches \"" .. ascii(hub.honQ or "") .. "\".", { color = TOK.dim })
        end
        hub.keepScroll("honours|" .. tostring(hub.honCat) .. "|" .. tostring(hub.honQ or ""), ht)   -- #848
        return
    end
    local t = frame:addTable(2, { tabOrder = nextTab(), x = x, y = y, width = w,
                                  maxVisibleHeight = math.max(Helper.scaleY(60), bottom - y - Helper.scaleY(10)),
                                  backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 24)
    -- (last column left variable: reserveScrollBar needs one, #519)
    local function head(text)
        local r = t:addRow(false, {})
        r[1]:setColSpan(2):createText(ascii(text), { color = TOK.accent, fontsize = 12 })
    end
    local function para(text, color)
        local r = t:addRow(false, {})
        r[1]:setColSpan(2):createText(ascii(text), { color = color or TOK.label, wordwrap = true })
    end
    -- ascii() flattens control characters, so the manual's line breaks are kept by cleaning each line on its own
    -- (live #597: every rank's Commands / Reports to / Must ask you first ran together as one paragraph)
    local function lines(s)
        local out = {}
        for ln in (tostring(s or "") .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = ascii(ln) end
        return table.concat(out, "\n")
    end
    local function pair(left, right, lc, rc)
        local r = t:addRow(false, {})
        r[1]:createText(lines(left), { color = lc or TOK.value, wordwrap = true })
        r[2]:createText(lines(right), { color = rc or TOK.label, wordwrap = true })
    end
    -- #674 Ken: "the ranks tab needs to have the same sort of minimize ability ... that the fleet tab has, so we don't
    -- have to look at every rank at the same time, and do this for the SMESC tab ... with examples of each line and how
    -- they should/could work". Each rank and each SMESC heading is a [+]/[-] header row; every row stays in this ONE
    -- table (X4 draws at most 21 tables a frame).
    hub.docOpen = hub.docOpen or { rank_lieutenant = true, op_1 = true }   -- the first of each page open: it shows the pattern
    local function fold(key, title, sub)
        local open = hub.docOpen[key] == true
        local r = t:addRow(true, {})
        r[1]:setColSpan(2):createButton({ active = true, bgColor = open and TOK.sel or TOK.btn })
            :setText((open and "[-]  " or "[+]  ") .. ascii(title) .. ((sub and sub ~= "") and ("   -   " .. ascii(sub)) or ""),
                     { halign = "left", color = TOK.value })
        r[1].handlers.onClick = function() hub.docOpen[key] = not open; hub.refresh() end
        return open
    end
    local function all(keys)
        local r = t:addRow(true, {})
        r[1]:createButton({ active = true }):setText("Expand all", { halign = "center" })
        r[1].handlers.onClick = function() for _, k in ipairs(keys) do hub.docOpen[k] = true end; hub.refresh() end
        r[2]:createButton({ active = true }):setText("Collapse all", { halign = "center" })
        r[2].handlers.onClick = function() for _, k in ipairs(keys) do hub.docOpen[k] = nil end; hub.refresh() end
    end
    if hub.docPage == "RANKS" then
        head("RANKS AND RESPONSIBILITIES")
        para(fm.promote, TOK.value)
        local keys = {}
        for _, r in ipairs(ranks) do keys[#keys + 1] = "rank_" .. tostring(r.key) end
        all(keys)
        for _, r in ipairs(ranks) do
            if fold("rank_" .. tostring(r.key), tostring(r.abbr) .. "  " .. tostring(r.title) .. "  (" .. tostring(r.c2 or "") .. ")",
                    "commands " .. tostring(r.command)) then
                pair(tostring(r.abbr) .. "  " .. tostring(r.title) .. "\n" .. tostring(r.c2 or ""), br.FieldManualRank(r))
            end
        end
    elseif hub.docPage == "HONOURS AND AWARDS" then
        -- #728 every honour the fleet's regulations define, in precedence order: what it is for, how it is earned, who
        -- awards it - and plainly whether the fleet awards it yet (the guide never implies an unwired award is earnable)
        head("HONOURS AND AWARDS")
        para("Every decoration, ribbon and qualification in the Fleet's regulations, highest first. Your officers earn them from"
            .. " what actually happens - battles their ships fought, commands they held, operations they completed - and each one"
            .. " shows in their dossier with its citation (CORPS > OFFICER ROSTER). A repeat award is a star on the first, never a"
            .. " second medal. Higher ranks require them: see RANKS and each officer's NEXT RANK. Marked NOT YET AWARDED: the"
            .. " regulation exists, but the Fleet does not yet track the deed that earns it.", TOK.value)
        local guide = (br.HonoursGuide and br.HonoursGuide()) or {}
        local keys = {}
        for _, g in ipairs(guide) do keys[#keys + 1] = "hon_" .. g.code end
        all(keys)
        for _, g in ipairs(guide) do
            if fold("hon_" .. g.code, g.name, g.kind .. (g.live and "" or "   (not yet awarded)")) then
                pair("For", g.f .. (g.grades and ("\nGrades: " .. g.grades) or ""), TOK.accent, TOK.value)
                pair("How it is earned", g.req, TOK.accent, TOK.label)
                pair("Awarded by", g.by, TOK.accent, TOK.label)
                pair("Status", g.live and "Awarded by the Fleet today." or "NOT YET AWARDED - the Fleet does not yet track the deed that earns it.",
                     TOK.accent, g.live and TOK.good or TOK.dim)
            end
        end
    else
        head("OPERATION ORDER (SMESC) - A BLANK TO FILL IN")
        para(fm.opord_intro, TOK.value)
        local keys = { "op_issue", "op_example", "op_terms" }
        for i in ipairs(fm.opord) do keys[#keys + 1] = "op_" .. i end
        all(keys)
        for i, sec in ipairs(fm.opord) do
            if fold("op_" .. i, sec.head) then
                pair("Fill in", sec.blank, TOK.accent, TOK.value)
                pair("How it works", sec.how, TOK.accent, TOK.label)
                for _, e in ipairs(sec.ex or {}) do
                    pair("  " .. tostring(e[1]), "e.g. \"" .. tostring(e[2]) .. "\"\n" .. tostring(e[3]), TOK.value, TOK.label)
                end
            end
        end
        if fold("op_issue", "HOW TO ISSUE IT") then para(fm.issue, TOK.value) end
        if fold("op_example", "A FULL EXAMPLE ORDER") then para(fm.example, TOK.label) end
        if fold("op_terms", "WORDS YOU WILL HEAR") then para(fm.terms, TOK.label) end
        -- #678 WRITE YOUR ORDER: the form, in this window (Ken: no pen, no paper, no Alt-Tab); copy it, paste it into
        -- the officer's comm. Rows of the same table (21-a-frame budget).
        if hub.docOpen.op_write == nil then hub.docOpen.op_write = true end
        hub.opDraft = hub.opDraft or {}
        if fold("op_write", "WRITE YOUR ORDER") then
            for _, f in ipairs(br.SMESC_FIELDS or {}) do
                local r = t:addRow(true, {})
                r[1]:createText(ascii(f.head .. "  -  " .. f.label), { color = TOK.accent })
                r[2]:createEditBox({ height = Helper.standardButtonHeight, defaultText = ascii(hub.opDraft[f.id] or ""),
                                     maxChars = 240, selectTextOnActivation = false })
                r[2].handlers.onTextChanged = function(_, text, tc) if text ~= nil then hub.opDraft[f.id] = text end end
                r[2].handlers.onEditBoxDeactivated = function(_, text) if text ~= nil then hub.opDraft[f.id] = text end; hub.refresh() end
            end
            local composed = br.SmescCompose and br.SmescCompose(hub.opDraft) or ""
            pair("YOUR ORDER", (composed ~= "") and composed or "(fill in the lines above - only what you need)", TOK.value, (composed ~= "") and TOK.value or TOK.dim)
            local br2 = t:addRow(true, {})
            br2[1]:createButton({ active = composed ~= "" }):setText("COPY TO CLIPBOARD", { halign = "center" })
            br2[1].handlers.onClick = function()
                local ok = pcall(function()
                    local ffi = require("ffi")
                    pcall(function() ffi.cdef[[ bool CopyToClipboard(const char*const text); ]] end)
                    ffi.C.CopyToClipboard(ascii(composed))
                end)
                hub.opMsg = ok and "Copied - open the officer's comm and paste it (Ctrl+V)." or "Copy failed - select the order text instead."
                hub.refresh()
            end
            br2[2]:createButton({ active = true }):setText("CLEAR", { halign = "center" })
            br2[2].handlers.onClick = function() hub.opDraft, hub.opMsg = {}, nil; hub.refresh() end
            if hub.opMsg then para(hub.opMsg, TOK.good) end
        end
    end
end

-- ---- 1j SETTINGS --------------------------------------------------------------------------
-- #769 (Ken 2026-10-24: "each individual setting needs to be like a dropdown ... the same way the honors and awards work";
-- "categorized like political, economical, military, and social, and then other"). One row per setting, like a medal on
-- HONOURS AND AWARDS: its name and its CURRENT value; open it for what it does and the controls. The controls say what
-- they SET (ON / OFF side by side, the current one lit) - never a button labelled with the opposite of the state beside
-- it, which is what made the old page unreadable. One scrolling table per page (X4 draws at most ~21 tables a frame).
local SET_CATS = { "POLITICAL", "ECONOMIC", "MILITARY", "SOCIAL", "KEYS", "JEV", "OTHER" }   -- SPEC-854 KEYS: aic_keys.lua   -- SPEC-JEV-1 JEV
-- the six systems the MD owns (ai_influence_backend.xml Toggles): flip the live flag and persist it, exactly as the
-- channel commands do ("plague off" also purges the outbreaks)
local SYS_FLAG = { dnd = "DND_ENABLED", esp = "ESPIONAGE_ENABLED", obits = "OBITS_ENABLED", plague = "PLAGUE_ENABLED",
                   treas = "TREASURY_ENABLED", vet = "VET_ENABLED" }
-- (the settings pass: the dice are a matter of conversation - SOCIAL, not OTHER)
local SYS_CAT = { esp = "POLITICAL", treas = "ECONOMIC", vet = "MILITARY", obits = "SOCIAL", plague = "SOCIAL", dnd = "SOCIAL" }
-- the six as aic_uix.lua lists them (HUB_TOGGLES), so their rows stay listed - unavailable - when that list cannot be had
local SYS_ROWS = {
    { key = "dnd", cmd = "dnd on | off", label = "D&D skill checks", note = "The dice decide how a persuasion, bribe, threat, deception or recruitment lands." },
    { key = "esp", cmd = "espionage on | off", label = "Espionage", note = "Agent networks tick: recruit, embed, rise, report, expose." },
    { key = "obits", cmd = "obits on | off", label = "Obituaries", note = "Named NPCs who die are reported, and the ones who knew them remember." },
    { key = "plague", cmd = "plague on | off", label = "Station contagion", note = "Outbreaks spread between stations and strike the workforce." },
    { key = "vet", cmd = "veterancy on | off", label = "Veterancy and battle honours", note = "Ships remember their battles and kills." },
    { key = "treas", cmd = "treasury on | off", label = "Faction treasuries", note = "Factions can only pay what their economy earns." },
}
hub.SYS_ROWS = SYS_ROWS
-- #822 comms range, three ways (Ken 2026-10-25), persisted by MD like the six systems
local RANGE_OPTS = { { id = "0", text = "OFF" }, { id = "1", text = "ON" }, { id = "2", text = "SATELLITE" } }
function hub.setRange(n)
    local br = rawget(_G, "AI_Influence")
    n = math.max(0, math.min(2, math.floor(tonumber(n) or 0)))
    if br then br.RANGE_MODE = n end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { range = n }) end)
    log("SETTING range = " .. RANGE_OPTS[n + 1].text)
end
-- SELFDEF standing orders under fire, three ways, persisted by MD (Toggles.$selfdef)
local SELFDEF_OPTS = { { id = "0", text = "OFF" }, { id = "1", text = "RETURN FIRE" }, { id = "2", text = "ENGAGE IN RANGE" } }
function hub.setSelfDef(n)
    local br = rawget(_G, "AI_Influence")
    n = math.max(0, math.min(2, math.floor(tonumber(n) or 2)))
    if br then br.SELFDEF_MODE = n end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { selfdef = n }) end)
    log("SETTING self-defence = " .. SELFDEF_OPTS[n + 1].text)
end
-- #840 how long people keep their memories (game days; Forever = no fading)
-- #880 the unit is the game HOUR (gameDay = game seconds / 3600): the labels said DAYS
local MEM_OPTS = { { id = "7", text = "7 HOURS" }, { id = "15", text = "15 HOURS" }, { id = "30", text = "30 HOURS" },
                   { id = "60", text = "60 HOURS" }, { id = "120", text = "120 HOURS" }, { id = "0", text = "FOREVER" } }
-- #880 Long memory and Memory depth (SPEC-880)
local LTM_OPTS = { { id = "0", text = "OFF" }, { id = "1", text = "KEYWORD" }, { id = "2", text = "FULL" } }
local DEPTH_OPTS = { { id = "1", text = "LIGHT" }, { id = "2", text = "STANDARD" }, { id = "3", text = "DEEP" }, { id = "4", text = "EVERYTHING" } }
local FOCUS_OPTS = { { id = "1", text = "STRICT" }, { id = "2", text = "NORMAL" }, { id = "3", text = "LOOSE" } }   -- #884 Recall focus
function hub.setLongMemory(n)
    local br = rawget(_G, "AI_Influence")
    n = math.max(0, math.min(2, math.floor(tonumber(n) or 2)))
    if br then br.LONG_MEMORY = n end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { ltm = n }) end)
    log("SETTING long memory = " .. ({ [0] = "off", "keyword", "full" })[n])
end
function hub.setRecallFocus(n)
    local br = rawget(_G, "AI_Influence")
    n = math.max(1, math.min(3, math.floor(tonumber(n) or 2)))
    if br then br.RECALL_FOCUS = n end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { recall = n }) end)
    log("SETTING recall focus = " .. ({ "strict", "normal", "loose" })[n])
end
-- #766e/#84 War fronts (aic_fronts.lua, md/aic_fronts.xml), persisted by MD (Toggles.$fronts) like the systems; ON by default
function hub.setFronts(on)
    local br = rawget(_G, "AI_Influence")
    on = on and true or false
    if br then br.FRONTS_ON = on end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { fronts = on and 1 or 0 }) end)
    log("SETTING war fronts = " .. (on and "ON" or "OFF"))
end
function hub.setMemDepth(n)
    local br = rawget(_G, "AI_Influence")
    n = math.max(1, math.min(4, math.floor(tonumber(n) or 2)))
    if br then br.MEM_DEPTH = n end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { memdepth = n }) end)
    log("SETTING memory depth = " .. ({ "light", "standard", "deep", "vast" })[n])
end
function hub.setMemSpan(n)
    local br = rawget(_G, "AI_Influence")
    n = math.max(0, math.min(365, math.floor(tonumber(n) or 30)))
    if br then br.MEM_SPAN = n end
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { memspan = n }) end)
    log("SETTING memory span = " .. (n == 0 and "forever" or (n .. " game hours")))   -- defect 3: hours since #880, not days
end
function hub.setSystem(key, on)
    local br = rawget(_G, "AI_Influence")
    local f = SYS_FLAG[key]
    if not (br and f) then return false end
    br[f] = on and true or false
    pcall(function() AddUITriggeredEvent("ai_influence", "toggles_persist", { [key] = on and 1 or 0 }) end)
    if key == "plague" and not on then pcall(function() AddUITriggeredEvent("ai_influence", "plague_off", {}) end) end
    log("SETTING " .. key .. " = " .. (on and "ON" or "OFF"))
    return true
end

-- ---- the settings pass (Ken 2026-10-27: "I am using the settings menu as a metric for what features we have ... surface all
-- features as modifiable, toggle on/off/other, adjust values"; the feature audit's section 3). Each tab is drawn in sub-headed
-- groups, in this order; a row names its group (group =) or takes its id's group below; a row with neither leads the tab.
local SET_GROUPS = {
    POLITICAL = { "COUNCILS", "DIPLOMACY", "ACCORDS", "GRIEVANCES", "VASSALS", "ESPIONAGE", "GOVERNMENT", "LAWS" },   -- GB1 GOVERNMENT   -- #898 GRIEVANCES and its laws
    ECONOMIC = { "TREASURIES", "TRIBUTE", "NEGOTIATION", "CONTRACTS", "WARSHIP TRADE", "MARKETS", "GOVERNORS", "YOUR ACCOUNT", "THE PURSE", "YOUR STATIONS", "STATECRAFT", "DEBTS", "LOANS", "INSPECTIONS", "TRADE WAR", "LAWS" },
    MILITARY = { "ORDERS", "INITIATIVE", "OFFICERS", "PERSONNEL", "PROMOTIONS", "CAREERS", "TRACKING", "HONOURS AND JUSTICE", "DOCTRINE", "SUPPORT", "FLEET SERVICE", "AI FORCES", "LAWS" },
    SOCIAL = { "MEMORY", "CONVERSATION", "CREW LIFE", "WORLD", "THE PRESS" },   -- #901 S1
    KEYS = {},
    JEV = { "JEV" },   -- CLAUDE SPEC-JEV-1 (#202)
    OTHER = { "DEBUG", "COMMS", "MESSAGES", "CONNECTION", "MODELS", "THINKING", "SAVES", "INTERFACE", "LAWS", "PROMPTS" },   -- + LAYERS-1 MODELS   -- + VOICE-ALL MESSAGES   -- + RU PROMPTS
}
hub.SET_GROUPS = SET_GROUPS
hub.SET_CATS = SET_CATS   -- UI-24 the SETTINGS board counts the same tabs
local SET_ARM_S = 8   -- seconds a destructive OFF stays armed (galactic politics: the second press must follow the first)
hub.SET_ARM_S = SET_ARM_S
local GROUP_OF = {
    s_enabled = "COUNCILS", s_gap = "COUNCILS", s_jitter = "COUNCILS", s_spacing = "COUNCILS", s_thresh = "COUNCILS", law_councils = "COUNCILS",
    sys_esp = "ESPIONAGE", sys_treas = "TREASURIES", s_reinforce = "AI FORCES", sys_vet = "HONOURS AND JUSTICE", selfdef = "ORDERS",
    c_estab = "PROMOTIONS", c_fieldsteps = "PROMOTIONS", c_career = "CAREERS", c_reach = "CAREERS",
    c_careerWho = "CAREERS", c_careerOffice = "CAREERS", c_careerOps = "CAREERS", c_careerLogi = "CAREERS",   -- live 2026-11-03: they
    c_careerFront = "CAREERS", c_careerRest = "CAREERS", law_plain = "DOCTRINE",                            -- led the MILITARY tab
    t_player = "TRACKING", t_playerMax = "TRACKING", t_minRank = "TRACKING", t_ai = "TRACKING", t_aiMax = "TRACKING", t_rivals = "TRACKING",
    d_enabled = "DOCTRINE", d_officerOwn = "DOCTRINE", d_routing = "DOCTRINE", d_amend = "DOCTRINE", law_officers = "DOCTRINE",
    memspan = "MEMORY", ltm = "MEMORY", memdepth = "MEMORY", recall = "MEMORY", sys_dnd = "CONVERSATION",
    sys_obits = "CREW LIFE", sys_plague = "WORLD", range = "COMMS",
}
function hub.settingGroup(it) return (type(it) == "table") and (it.group or GROUP_OF[it.id]) or nil end
-- the hotkeys as aic_keys.lua defines them, so their rows stay listed (unavailable) when that file did not run (defect 7)
local KEY_ROWS = { { id = "hub", label = "Open the AiLive hub", default = "CTRL+SHIFT+U" },
                   { id = "hail", label = "Hail your target's captain - or answer a call", default = "CTRL+SHIFT+B" },
                   { id = "tracker", label = "Open the battle tracker", default = "CTRL+SHIFT+J" },
                   { id = "away", label = "Send a caller away (they leave word)", default = "CTRL+SHIFT+K" } }
local function thousands(n)
    n = math.floor(tonumber(n) or 0)
    local s = tostring(math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if s:sub(1, 1) == "," then s = s:sub(2) end
    return ((n < 0) and "-" or "") .. s
end
local function cr(v) return thousands(v) .. " CR" end
local function num(word, plural) return function(v) v = tonumber(v) or 0; return thousands(v) .. " " .. ((v == 1) and word or (plural or (word .. "S"))) end end
local function offOr(f) return function(v) if (tonumber(v) or 0) <= 0 then return "OFF" end; return f(v) end end
local function plain(v) return tostring(v) end
-- every knob on aic_tune.lua's card: { key, cat, group, kind, label, note, fmt (step) | opts { {value, TEXT} } (choice) }.
-- kind is said here too, so a row draws (unavailable) even when aic_tune.lua did not run. Player text only - in-world.
local TUNE_ROWS = {
    { "u_requests","MILITARY","FLEET SERVICE","bool","Ships ask for repairs and supplies",
      "Your warships can put real damage and known supply shortages before you. They keep their orders until you approve a yard visit. OFF: no new inspections or requests; existing outcomes remain on record. Officers never spend on their own." },
    { "u_who","MILITARY","FLEET SERVICE","choice","Who may ask",
      "CAPITAL SHIPS: L and XL warships. FLEET COMMANDERS: also ships with subordinates. ALL WARSHIPS: also unattached small craft. Small craft under another commander do not file separately.",opts={{1,"CAPITAL SHIPS"},{2,"+ FLEET COMMANDERS"},{3,"ALL WARSHIPS"}} },
    { "u_scan","MILITARY","FLEET SERVICE","choice","Ships checked",
      "A round through your Officer Corps. Each ship is inspected at most once every 30 game minutes; ordinary damage needs two spaced observations. These checks make no calls to the conversation service.",opts={{1,"6 EVERY 20 MIN"},{2,"12 EVERY 10 MIN"},{3,"24 EVERY 5 MIN"}} },
    { "u_hull","MILITARY","FLEET SERVICE","choice","Ask for repairs below",
      "Ordinary damage must stay below this line at two inspections. If her engineer is visibly restoring her above it, she waits. Critical damage may be reported at once.",opts={{40,"40% HULL"},{60,"60% HULL"},{80,"80% HULL"}} },
    { "u_ammo","MILITARY","FLEET SERVICE","choice","Ask for ammunition below",
      "Missiles and countermeasures below this share of capacity may be requested. Known deployables use25% and require an earlier observation. Only observed loadout types are replenished. OFF: no supply requests or new supply purchases; hull repair remains available.",opts={{0,"OFF"},{10,"10%"},{25,"25%"},{50,"50%"}} },
    { "u_cool","MILITARY","FLEET SERVICE","choice","The same ship asks again after",
      "Game hours after the last decision; twice as long after a refusal. A ship has at most one open request.",opts={{1,"1 GAME HOUR"},{2,"2 GAME HOURS"},{4,"4 GAME HOURS"},{8,"8 GAME HOURS"}} },
    { "u_stand","MILITARY","FLEET SERVICE","choice","A request or unfulfilled approval stands for",
      "Game hours before it expires. An unanswered request never buys anything. An approval that never reaches a yard lapses and releases its commitment.",opts={{12,"12 GAME HOURS"},{24,"24 GAME HOURS"},{48,"48 GAME HOURS"}} },
    { "u_reach","MILITARY","FLEET SERVICE","choice","Yards a ship may go to",
      "Known non-hostile yards capable of repairing her class. Your own usable yards come first; other candidates must fit the approved ceiling.",opts={{0,"HER SECTOR"},{1,"1 JUMP"},{3,"3 JUMPS"}} },
    { "u_write","MILITARY","FLEET SERVICE","bool","Captains write their requests",
      "A captain may select observed repairs or supplies or explain why she can manage. The ship's log appears first while her words wait. OFF: requests remain useful log entries. Nothing here approves spending." },
    { "u_perHour","MILITARY","FLEET SERVICE","step","Requests written per hour",
      "Across your fleet, per rolling real hour of play. Urgent ones go first. The shared allowance for governors and requests also applies; held requests wait.",fmt=num("REQUEST") },
    { "u_notify","MILITARY","FLEET SERVICE","choice","Requests reach your inbox",
      "Only requests that actually reach you are listed. DIGEST groups new records. URGENT AT ONCE allows a critical notice at most once per 30 game minutes. Losses and lapses always arrive alone.",opts={{1,"DIGEST"},{2,"DIGEST, URGENT AT ONCE"},{3,"EACH"}} },
    { "u_digest","MILITARY","FLEET SERVICE","choice","A letter of new requests every",
      "Game hours, only when something changed. Detailed decisions and outcomes stay on POWER > REQUESTS.",opts={{1,"1 GAME HOUR"},{2,"2 GAME HOURS"},{4,"4 GAME HOURS"}} },
    { "u_tol","MILITARY","FLEET SERVICE","choice","Room for the yard's price",
      "Your approval ceiling is the estimate plus this margin, printed on the button. A later price above it needs a fresh decision; it is never paid silently.",opts={{5,"5%"},{15,"15%"},{30,"30%"}} },
    { "u_floor","ECONOMIC","THE PURSE","choice","Keep in reserve",
      "Uncommitted savings protected at approval and again before payment. Going below them needs a third press naming the dip. KEEP WHAT I HAVE on POWER > REQUESTS can keep any 100,000 Cr step.",
      opts={{0,"NONE"},{250000,"250,000 CR"},{1000000,"1,000,000 CR"},{5000000,"5,000,000 CR"},{20000000,"20,000,000 CR"},{50000000,"50,000,000 CR"}},customFmt=function(v)return 'KEPT AT '..cr(v) end },
    { "u_goal","ECONOMIC","THE PURSE","choice","Saving for",
      "Shown beside your repair decisions. Your reserve is what protects it; setting a goal alone does not refuse a repair.",opts={{0,"NOTHING"},{10000000,"10,000,000 CR"},{25000000,"25,000,000 CR"},{50000000,"50,000,000 CR"},{100000000,"100,000,000 CR"},{250000000,"250,000,000 CR"}} },

    -- ECONOMIC
    { "e_treasBite", "ECONOMIC", "TREASURIES", "choice", "How hard war and shortages bite",
      "How much a faction's income falls for each of its stations short of goods and each war it fights. LIGHT: half as much."
      .. " HARSH: half again as much. What it can spend, save and pay follows.", opts = { { 1, "LIGHT" }, { 2, "STANDARD" }, { 3, "HARSH" } } },
    { "e_treasCap", "ECONOMIC", "TREASURIES", "step", "A treasury saves up to",
      "A faction's reserve stops growing at this many hours of its income. A reserve already above it is kept.", fmt = num("HOUR OF INCOME", "HOURS OF INCOME") },
    { "e_tribCeil", "ECONOMIC", "TRIBUTE", "step", "Tribute ceiling per hour",
      "No vassal pays more than this an hour, whatever its income and its rate - and only from what its treasury holds.", fmt = cr },
    { "e_tribAsk", "ECONOMIC", "TRIBUTE", "step", "Tribute you ask by default",
      "The tribute in an offer of protection when you name no rate. The realm's council still decides whether to accept.",
      fmt = function(v) return tostring(v) .. "% OF ITS INCOME" end },
    { "e_negTrust", "ECONOMIC", "NEGOTIATION", "bool", "Deal size follows your standing",
      "An envoy will not sign a deal bigger than your standing with their faction allows - 10 million at the bottom, 3 billion at the"
      .. " top; an argument that lands lifts it one rung. OFF: any size." },
    { "e_negPatience", "ECONOMIC", "NEGOTIATION", "step", "Envoy patience",
      "How many rounds an envoy haggles before they walk away, before their own greed and nerve move it (never fewer than 2 or more than 8).",
      fmt = num("ROUND") },
    { "e_negDesperate", "ECONOMIC", "NEGOTIATION", "choice", "What desperation is worth",
      "How much more a faction outnumbered in its war will give for a warship. LOW: a quarter more. STANDARD: half again. HIGH: double.",
      opts = { { 1.25, "LOW" }, { 1.5, "STANDARD" }, { 2.0, "HIGH" } } },
    { "e_negBribe", "ECONOMIC", "NEGOTIATION", "step", "Bribe at the table",
      "What a bribe costs you: this share of everything on the table, between 20,000 and 5,000,000 Cr - paid only if they take it.",
      fmt = function(v) return tostring(v) .. "% OF THE DEAL" end },
    { "e_negStep", "ECONOMIC", "NEGOTIATION", "choice", "Credit steps at the table",   -- CLAUDE #108 (UI-16)
      "How far each credit button at the negotiation table moves the sum: the small buttons one step, the large ten. 10K suits a station's wares, 1M a warship.",
      opts = { { 10000, "10K" }, { 100000, "100K" }, { 1000000, "1M" } } },
    { "e_supplyOn", "ECONOMIC", "CONTRACTS", "bool", "Supply contracts",
      "A station manager may sign you to keep their station supplied, their faction paying a premium on each hour met."
      .. " OFF: no new contract is signed; those you hold run to their end." },
    { "e_supplyPrem", "ECONOMIC", "CONTRACTS", "step", "Premium a manager may ask", "The most a supply contract may pay on top of the market price.",
      fmt = function(v) return tostring(v) .. "%" end },
    { "e_supplyShorts", "ECONOMIC", "CONTRACTS", "step", "Short hours before a contract breaks",
      "A contract is broken - on your record - after this many hours in a row without the agreed delivery.", fmt = num("HOUR") },
    { "e_supplyMax", "ECONOMIC", "CONTRACTS", "step", "Contracts at once", "How many supply contracts you may hold at the same time.", fmt = plain },
    -- CLAUDE 861 DEC-199 LEVERAGE-TERMS (Gemini cb062a3c, aic_supply.lua/aic_treasury.lua): an advance at signing, paid back by deliveries
    { "e_supplyAdvance", "ECONOMIC", "CONTRACTS", "bool", "Buyers may pay an advance",
      "ON: when you sign a supply contract, the buyer may pay part of it up front from their own treasury - never more than they"
      .. " can spare. Your deliveries pay it back. If the contract breaks or runs out first, you owe the rest as a debt, and lenders"
      .. " and buyers know it. OFF: no advances; you are paid on delivery as before." },
    -- GEMINI SPEC-BUILD-SUPPLY-1 (AGENT-WAYS): construction-storage deliveries & manager recall (aic_rows_codex.lua)
    { codex = "BSUP1" },
    -- END GEMINI SPEC-BUILD-SUPPLY-1
    -- CLAUDE 649 BL-PORT-1 slice 2a (ledger DEC-179): the delivery errand (aic_errand.lua)
    { "e_errands", "ECONOMIC", "CONTRACTS", "bool", "Station managers offer errands",
      "ON: a manager who writes to you about an open order asks for a set amount within a number of hours. Hail them and say you"
      .. " will bring it to take the errand; every sale of that ware there by your ships counts, and the manager tells you how it"
      .. " ended. Keeping one counts for you at that station. OFF: managers only ask whether you could supply the order." },
    { "e_errandMax", "ECONOMIC", "CONTRACTS", "choice", "Errands you can hold at once",
      "How many errands you may have taken and not yet finished. While you hold that many, managers write plain requests.",
      opts = { { 1, "1" }, { 3, "3" }, { 5, "5" } } },
    { "e_errandSize", "ECONOMIC", "CONTRACTS", "choice", "Largest errand",
      "The most a manager may ask for in one errand, by the worth of the goods at the order's price: SMALL about 250,000 Cr,"
      .. " MEDIUM about 1,000,000 Cr, LARGE about 5,000,000 Cr.",
      opts = { { 1, "SMALL" }, { 2, "MEDIUM" }, { 3, "LARGE" } } },
    { "e_errandTop", "ECONOMIC", "CONTRACTS", "choice", "Top-up for an errand kept",
      "The most a manager may promise on top of the market price when you bring all of an errand in time. The manager chooses"
      .. " inside it, and promises none when their realm's treasury cannot bear it. The realm pays it as it can; what it cannot"
      .. " pay yet stays owed. NONE: errands pay the market price only. A top-up already owed to you is still paid.",
      opts = { { 0, "NONE" }, { 10, "UP TO 10%" }, { 25, "UP TO 25%" } } },
    -- CLAUDE SUP-1 pairing (Codex 68fce86e reads it through A.SupplyShareMode; inert until this row is loaded)
    { "e_supplyShare", "ECONOMIC", "CONTRACTS", "choice", "What a buyer tells you",
      "THEIR OWN TOTALS: a station you supply under contract tells you each hour what it received from you and from every other"
      .. " supplier together, and its manager weighs those totals when your contract comes up for renewal. ONLY WHAT YOUR SENSORS"
      .. " SAW: you hear only of your own deliveries. NOTHING: no statements are sent; your contracts run as before.",
      opts = { { "buyer", "THEIR OWN TOTALS" }, { "sensor", "ONLY WHAT YOUR SENSORS SAW" }, { "off", "NOTHING" } } },
    { "e_econClaims", "ECONOMIC", "CONTRACTS", "bool", "Claims of contracts and charges are checked",
      "ON: when someone says a contract was signed or a sum will be charged and nothing of the kind happened, you are told it was not"
      .. " done, and they remember it. OFF: such claims pass unremarked." },
    { "e_contracts", "ECONOMIC", "CONTRACTS", "choice", "Crisis and shipyard contracts",
      "A station out of energy cells, or a shipyard stalled for want of a ware, posts a paid delivery. CRISES ONLY: energy cells only."
      .. " OFF: neither is posted. War contracts are not affected.", opts = { { 0, "OFF" }, { 1, "CRISES ONLY" }, { 2, "ALL" } } },
    { "e_warAsk", "ECONOMIC", "WARSHIP TRADE", "bool", "Factions at war ask you for warships",
      "A faction at war that cannot build its own may ask you for warships - to give, to sell, or to refuse. OFF: it never asks you." },
    { "e_warAi", "ECONOMIC", "WARSHIP TRADE", "bool", "AI factions trade warships",
      "It may also ask another faction, whose leadership gives, sells (one counter-offer each way) or refuses. OFF: it asks only you." },
    -- CLAUDE 760 WARNEED-WIDE (Codex's MD toggle Toggles.$warneedwide)
    { "e_warneedWide", "ECONOMIC", "WARSHIP TRADE", "choice", "Who may seek warships",
      "A realm at war looks for warships to buy. OUTNUMBERED TOO: also a realm with its own yards that is outnumbered by an enemy"
      .. " (60% of its strength or less) or lost three or more warships in a day. NO YARDS ONLY: only a realm with no working shipyard"
      .. " or wharf left. Either way its leaders still decide, the seller answers, and the treasury pays.",
      opts = { { 0, "NO YARDS ONLY" }, { 1, "OUTNUMBERED TOO" } } },
    -- CLAUDE (Codex paused) 614 MARKET-READ-1 (Ken 2026-11-12)
    { "e_marketRead", "ECONOMIC", "MARKETS", "bool", "Your captains read the local market",
      "Ask one of your own captains what is on sale, where to buy a ware or who buys her cargo, and she answers from her trade"
      .. " computer: the live offers at stations you know in the sector her ship is in. Nothing beyond that sector, nothing at"
      .. " a station you have not discovered. OFF: she has no market data unless you bought or surveyed it." },
    { "e_tradeCouncil", "ECONOMIC", "MARKETS", "bool", "Allied trade councils",
      "When a faction runs short of a ware a realm that is not its enemy holds in surplus, their councils may agree a supply pact, and"
      .. " real cargo moves between their stations. OFF: no council, no pact." },
    { "e_tradeTalks", "ECONOMIC", "MARKETS", "choice", "Realms bargain over trade",   -- CLAUDE TRADE-TALKS-1
      "NEGOTIATED: the short realm's council offers a pact - ware, amount, price, how long - and the supplier's council accepts, counters"
      .. " once or refuses; each delivered shipment is paid from the buyer's treasury to the supplier's, once; two unpaid shipments break it."
      .. " AS BEFORE: allied councils agree supply pacts as they did, at no price.",
      opts = { { 1, "NEGOTIATED" }, { 0, "AS BEFORE" } } },
    { "e_convoyEscort", "ECONOMIC", "MARKETS", "choice", "Realm convoys take escorts",   -- CLAUDE build 1028 (#185)
      "A realm shipping goods under a trade pact can send one of its own fighters or corvettes with the freighter. IN DANGER: only when"
      .. " the route passes a sector held by a realm at war with either side, or by the Xenon or the Kha'ak. ALWAYS: every shipment."
      .. " The escort is a ship the realm already has, near the supplier, and it returns to its duties when the delivery ends."
      .. " OFF: freighters fly alone.",
      opts = { { 1, "IN DANGER" }, { 2, "ALWAYS" }, { 0, "OFF" } } },
    { "e_priceFloor", "ECONOMIC", "MARKETS", "choice", "Prices your people act on",
      "Your captains know only prices they or your sources have seen, and a price grows stale with age and doubt. They will not trade"
      .. " on one below this. ANY THEY HOLD: even old news.", opts = { { 5, "ANY THEY HOLD" }, { 15, "RECENT" }, { 30, "FRESH ONLY" } } },
    { "e_favours", "ECONOMIC", "MARKETS", "bool", "Paid favours",
      "A station manager may sell you a trade dossier, priority stock, or a blind eye from their faction's security."
      .. " OFF: managers no longer offer them; one already paid for is still handed over." },
    { "e_payCap", "ECONOMIC", "MARKETS", "step", "Largest sum asked in conversation",
      "The most anyone may ask of you in one payment while you talk. Every payment still waits for your second press.", fmt = cr },
    { "e_govSectors", "ECONOMIC", "GOVERNORS", "step", "Sectors per governor",
      "How many sectors you may name when you appoint a governor: \"I appoint you governor of Argon Prime and The Reach.\"", fmt = num("SECTOR") },
    { "e_govEvery", "ECONOMIC", "GOVERNORS", "choice", "Governor reviews every",
      "How often a governor looks over their sectors and re-tasks the ships you gave them. A campaign runs for many hours: half an hour"
      .. " lets a governor keep up without re-ordering their ships every few minutes.",
      opts = { { 15, "15 MIN" }, { 30, "30 MIN" }, { 60, "60 MIN" } } },
    { "e_govShips", "ECONOMIC", "GOVERNORS", "step", "Ships re-tasked per review",
      "The most ships one review may give new work - so a governor changes what needs changing, not everything.", fmt = plain },
    { "e_govReports", "ECONOMIC", "GOVERNORS", "choice", "Governor reports",
      "HOURLY: a report each hour, and sooner when one of their ships is under fire or a threat appears. URGENT ONLY: only those."
      .. " OFF: they govern without writing to you.", opts = { { 0, "OFF" }, { 1, "URGENT ONLY" }, { 2, "HOURLY" } } },
    { "e_govMemory", "ECONOMIC", "GOVERNORS", "choice", "Governors remember",
      "What a governor reads at their review besides the day's facts. REPORTS AND ANSWERS: their own last reports that bear on their"
      .. " station and sectors, and military command's answers to their security requests - a request still pending is said to be"
      .. " pending, so they do not file it again. ANSWERS ONLY / REPORTS ONLY: one of the two. OFF: neither, as before.",
      opts = { { 3, "REPORTS AND ANSWERS" }, { 2, "ANSWERS ONLY" }, { 1, "REPORTS ONLY" }, { 0, "OFF" } } },
    { "e_govStations", "ECONOMIC", "GOVERNORS", "bool", "Governors watch your stations",
      "ON: your stations are looked over as the game itself judges them - a manager seated, cargo drones aboard, a trader or miner"
      .. " assigned, a builder for a waiting build, money for production, an input running out. A governor is told what the stations"
      .. " in their sectors need, at each review and when you speak to them, and each sector's file on the GOVERNMENT board lists it."
      .. " OFF: no station is looked over; governors and the board know only the stations' names." },
    { "e_govStnReports", "ECONOMIC", "GOVERNORS", "choice", "Station reports",
      "When a governor writes to you about the stations in their sectors. WHEN SOMETHING CHANGES: once when a station comes to need"
      .. " something, and once when it is put right. EVERY ELIGIBLE REVIEW: at each review that has something to say. OFF: they know,"
      .. " and tell you only when you ask. \"Governor reports\" above still rules: OFF or URGENT ONLY there silences these too, and"
      .. " HOURLY keeps them to its pace.",
      opts = { { 1, "WHEN SOMETHING CHANGES" }, { 2, "EVERY ELIGIBLE REVIEW" }, { 0, "OFF" } } },
    -- CLAUDE #209 SPEC-GOV-ACT-1 (Gemini c61a5cf5, aic_governor.lua): governors put their stations right instead of writing about it
    { "e_govAct", "ECONOMIC", "GOVERNORS", "choice", "Governors act on station problems",
      "STATION CARE: at each review a governor puts right what a station of yours in their sectors needs, within their powers - the"
      .. " station's cargo drones bought automatically, an input that is running out put on its buy list within the station's own"
      .. " limit - and notes any module they would build, for you to decide. When no probe charts a resource your stations mine, they"
      .. " may send one of the station's own miners (a skilled pilot with resource probes aboard, never a ship you fly or tasked by hand)"
      .. " to prospect their sectors, for at most 45 minutes. You are told what they did. WITH ALLOWANCE: they may also"
      .. " move money from your account into a station that cannot pay for its production, up to the daily allowance below."
      .. " REPORT ONLY: they tell you what a station needs and change nothing.",
      opts = { { 1, "STATION CARE" }, { 2, "WITH ALLOWANCE" }, { 0, "REPORT ONLY" } } },
    { "e_govActCap", "ECONOMIC", "GOVERNORS", "choice", "Governor daily allowance",
      "With WITH ALLOWANCE above: the most each governor may move from your account into your stations in one day. Every transfer"
      .. " is written in the logbook and your account history; past the allowance nothing is paid.",
      opts = { { 100000, "100,000 CR" }, { 25000, "25,000 CR" }, { 500000, "500,000 CR" }, { 2000000, "2 MILLION CR" } } },
    { "e_govAskNoShips", "ECONOMIC", "GOVERNORS", "bool", "Governors without civilian ships ask for security",
      "ON: a governor with no civilian ships to task still watches their sectors - with hostiles there, they may ask military command for help;"
      .. " they order nobody. Military ships stay visible for awareness. OFF: without civilian ships, they stay silent." },
    -- CLAUDE 861 GOV-COMMISSION-1 (Gemini f7044f7d + 218673d9, aic_shipbuild.lua): governors order warships from real yards, one hull per order
    -- CLAUDE GOV 6 slice 1 (GOV-POWERS-1): your governor raises a station's cargo-drone order when you ask (aic_govfit.lua)
    { "e_govFit", "ECONOMIC", "GOVERNORS", "choice", "Governors fit station drones",
      "ASK FIRST: tell your governor a station of his needs cargo drones and he puts the order before you - which station, how many."
      .. " Confirm it twice and the station's own supply order is raised; its manager buys the drones from the station's account, at"
      .. " market price, through the normal economy. Nothing is ordered without your word. ON: at each review he orders up to ten himself for"
      .. " a station of his with none aboard and none on order, and you are told. OFF: governors only report the shortage.",
      opts = { { 1, "ASK FIRST" }, { 2, "ON" }, { 0, "OFF" } } },
    -- CLAUDE GOV 7 slice 1 (GOV-POWERS-1): your governor seats a captain from a ship's own crew when you ask (aic_govseat.lua)
    { "e_govSeat", "ECONOMIC", "GOVERNORS", "choice", "Governors seat captains",
      "ASK FIRST: tell your governor a civilian ship of yours in his sectors needs a captain and he puts it before you. Confirm it"
      .. " twice and the best pilot among her own crew takes her helm once the channel is closed; you are told who. Nobody is hired and"
      .. " nothing is paid. ON: at each review he seats one himself on such a ship, and you are told. Warships and fighters answer to"
      .. " military command, not to him. OFF: governors only report a ship without a captain.",
      opts = { { 1, "ASK FIRST" }, { 2, "ON" }, { 0, "OFF" } } },
    { "e_govShipOrders", "ECONOMIC", "GOVERNORS", "choice", "Governors order warships",
      "A governor whose sectors need defending may order warships from a friendly wharf or shipyard they know. ASK FIRST: they"
      .. " propose the ship, the yard and the price, and nothing is ordered or paid until you say yes. ON: they order at once, within"
      .. " the daily limit below. OFF: they never order. Each ship is paid once, from your account, just before its yard takes the"
      .. " order; a yard that refuses gives that ship's money back. Finished ships join your fleet, not the governor's.",
      opts = { { 1, "ASK FIRST" }, { 2, "ON" }, { 0, "OFF" } } },
    { "e_govShipCap", "ECONOMIC", "GOVERNORS", "choice", "Governors spend on ships per day",
      "The most all your governors together may spend on ship orders in one day. An order that would go past it is refused and"
      .. " nothing is paid. The governors' log and SHIP ORDERS on the GOVERNMENT board show every order and why a yard refused.",
      opts = { { 20000000, "20 MILLION" }, { 5000000, "5 MILLION" }, { 50000000, "50 MILLION" }, { 0, "NO LIMIT" } } },
    -- #891 N1 YOUR STATIONS (aic_business.lua): your own station managers know their books and tell you when something is wrong
    { "e_ownNoPrice", "ECONOMIC", "YOUR STATIONS", "bool", "Your own people never name a price",
      "ON: a line in which one of your own officers or station managers bills you - a fee, a charge, a sum you owe - is taken out before"
      .. " you read it, and they remember they owe you service, not a bill; asked what they charge, they know they charge nothing."
      .. " OFF: their words reach you as written (no money moves either way)." },
    { "e_stnBooks", "ECONOMIC", "YOUR STATIONS", "bool", "Managers know the books",
      "Ask one of your station managers how business is going and they answer from the station's own books - sales and purchases,"
      .. " its account against what it needs, what is running short and what is filling up. OFF: they know only what they can see, and"
      .. " writes you no station reports." },
    { "e_stnReports", "ECONOMIC", "YOUR STATIONS", "choice", "Station managers report",
      "WHEN SOMETHING IS WRONG: a manager writes to you when their account runs short, an input is about to run out or a store is"
      .. " filling up - once for each, and again only if it clears and comes back, never within 6 hours. ALSO A DIGEST: and a short"
      .. " summary every so often."
      .. " A station outside your comms range waits until it is in range. OFF: they write nothing.",
      opts = { { 0, "OFF" }, { 1, "WHEN SOMETHING IS WRONG" }, { 2, "ALSO A DIGEST" } } },
    { "e_stnDigest", "ECONOMIC", "YOUR STATIONS", "step", "Digest every",
      "With ALSO A DIGEST, how often each manager sends you their summary.", fmt = num("HOUR") },
    { "e_stnPerHour", "ECONOMIC", "YOUR STATIONS", "step", "Station reports per hour",
      "How many times in an hour all your station managers together look over their books for you; the rest wait their turn. Each"
      .. " look is one call to Player2 (it uses tokens), whether or not they find something worth writing.", fmt = num("REPORT") },
    { codex = "S4A" }, -- CODEX S4A: existing account controls, no layout change.
    -- #890 STATECRAFT (aic_econ.lua): the realms' councils sanction each other
    { "e_econOn", "ECONOMIC", "STATECRAFT", "bool", "Councils use economic pressure",
      "A realm's council may warn a rival over a real harm - a sector taken, a shipyard lost, a spy caught, warships sold to its enemy -"
      .. " and at a later council sanction it: no warship trade and no supply runs between them. The other council gives in or defies."
      .. " OFF lifts every sanction and warning at once, in one report - press OFF twice. Back ON, none of them return.",
      confirmOff = "AGAIN: LIFT ALL" },   -- CLAUDE #105 (UI audit): a destructive OFF arms first
    { "e_sancHours", "ECONOMIC", "STATECRAFT", "step", "Sanctions last",
      "How long a sanction stands before it runs out. If its demand is still unmet then, the warning stands again for a day.", fmt = num("HOUR") },
    { "e_sancMax", "ECONOMIC", "STATECRAFT", "choice", "Strongest sanction",
      "TRADE: warship trade and supply runs between the two stop. FULL: after 6 hours a council may tighten it - a supply pact under"
      .. " way between them ends too.", opts = { { 1, "TRADE" }, { 2, "FULL" } } },
    { "e_sancSour", "ECONOMIC", "STATECRAFT", "choice", "Sanctions sour relations",
      "How much each sanction cools relations between the two realms. Never past hostility into war.",
      opts = { { 0, "NONE" }, { 1, "A LITTLE" }, { 2, "MORE" } } },
    { "e_sancQuiet", "ECONOMIC", "STATECRAFT", "step", "Quiet time after a sanction",
      "After a sanction is lifted or runs out, or its demand is met, the same council may not warn that realm again for this long.",
      fmt = num("HOUR") },
    -- #898 the grounds a warning may stand on (aic_harms.lua)
    { "e_groundH", "ECONOMIC", "STATECRAFT", "choice", "A harm is grounds for a sanction for",
      "How long after a harm a council may still warn the realm that did it.",
      opts = { { 24, "24 HOURS" }, { 72, "72 HOURS" }, { 168, "168 HOURS" } } },
    { "e_groundMin", "ECONOMIC", "STATECRAFT", "choice", "Smallest harm a sanction may answer",
      "MINOR: a single small harm is enough. MODERATE: small harms must add up first (see below). SERIOUS: only a station or"
      .. " capital ship destroyed, a spy caught or a warship sold to an enemy.", opts = { { 1, "MINOR" }, { 2, "MODERATE" }, { 3, "SERIOUS" } } },
    { "e_stackN", "ECONOMIC", "STATECRAFT", "step", "Small harms that add up",
      "How many small harms of one kind by one realm, within the time above, count as a real harm.", fmt = num("HARM") },
    { "e_stackVal", "ECONOMIC", "STATECRAFT", "choice", "Small losses that add up to",
      "Small harms of one kind by one realm also count as a real harm once the losses reach this much.",
      opts = { { 1000000, "1,000,000 CR" }, { 5000000, "5,000,000 CR" }, { 20000000, "20,000,000 CR" } } },
    { "e_afterPeace", "ECONOMIC", "STATECRAFT", "choice", "War harms count after a peace",
      "A sector taken or a station destroyed during a war may ground a demand for compensation this long after the peace.",
      opts = { { 0, "OFF" }, { 72, "72 HOURS" }, { 168, "168 HOURS" } } },
    { "e_maxOnTarget", "ECONOMIC", "STATECRAFT", "step", "Most sanctions on one realm",
      "No more than this many realms may warn or sanction one realm at the same time.", fmt = plain },
    { "e_familyH", "ECONOMIC", "STATECRAFT", "choice", "One warning per kind of quarrel every",
      "After a realm's warning over spying, arms or the like is met, it cannot warn the same realm over the same kind of"
      .. " harm again for this long. A warning that is defied can lead to an ultimatum instead.",
      opts = { { 72, "72 HOURS" }, { 168, "168 HOURS" }, { 336, "336 HOURS" } } },
    { "e_piracy", "ECONOMIC", "STATECRAFT", "bool", "Raids give grounds",
      "A realm may warn one whose raiders destroy its ships. Raids by realms the game keeps permanently hostile never give grounds.", lever = "piracy" },
    { "e_police", "ECONOMIC", "STATECRAFT", "choice", "Police actions give grounds",
      "SMUGGLERS CAUGHT: a realm may warn one whose ships are caught carrying its forbidden goods. BOTH WAYS: also one whose police"
      .. " destroyed its ship.", opts = { { 0, "OFF" }, { 1, "SMUGGLERS CAUGHT" }, { 2, "BOTH WAYS" } }, lever = "police" },
    { "e_yards", "ECONOMIC", "STATECRAFT", "choice", "Warships built for an enemy",
      "FACTS: a realm at war knows which shipyards build warships for its enemy and may denounce them. GROUNDS: it may also demand a"
      .. " fixed compensation. Shipyards take any buyer, so the yard's owner cannot stop it.",
      opts = { { 0, "OFF" }, { 1, "FACTS" }, { 2, "GROUNDS" } }, lever = "yard" },
    { "e_contest", "ECONOMIC", "STATECRAFT", "bool", "A contested sector gives grounds",
      "A realm may warn one that begins to contest a sector it holds.", lever = "contest" },
    { "e_foothold", "ECONOMIC", "STATECRAFT", "choice", "A growing foothold",
      "FACTS: a realm notices when another builds in its sectors and may denounce it. GROUNDS: repeated building may also lead to a"
      .. " warning.", opts = { { 1, "FACTS" }, { 2, "GROUNDS" } } },
    -- #893 YOUR ACCOUNT (AiLive > POWER > YOUR ACCOUNT)
    { "e_acctKeep", "ECONOMIC", "YOUR ACCOUNT", "step", "Recent entries kept at hand",
      "How many of your latest account entries are kept at hand. Older ones move to the archive - never away - which reaches as far"
      .. " back as Memory depth; past that the oldest are folded into exact totals.", fmt = num("ENTRY", "ENTRIES") },
    { "e_acctTell", "ECONOMIC", "YOUR ACCOUNT", "step", "Entries an officer can quote",
      "When you ask one of your own officers where your money went, they answer from this many of your latest entries.",
      fmt = num("ENTRY", "ENTRIES") },
    { "e_acctRcpt", "ECONOMIC", "YOUR ACCOUNT", "bool", "Receipts for trades on your orders",
      "When one of your officers buys or sells on your order, your account records the completed trade with the ship, wares and price."
      .. " OFF: those trades count under Everything else." },
    { "e_acctRcptWait", "ECONOMIC", "YOUR ACCOUNT", "step", "Wait for a trade you ordered",
      "How long your account waits for a trade you ordered. A later trade still counts under Everything else.", fmt = num("HOUR", "HOURS") },
    -- #892 LOANS (aic_loans.lua)
    { "e_inKindOn", "ECONOMIC", "DEBTS", "bool", "Goods in payment of unpaid rewards",
      "A council which cannot pay an earned debt may offer real goods. You choose whether to accept. OFF stops new offers; accepted collections continue. Unpaid balances remain owed either way." },
    { "e_inKindShare", "ECONOMIC", "DEBTS", "choice", "Station stock offered at most",
      "The largest share of observed product stock a council may offer: 25, 50 or 75 percent. No stock is reserved; only goods actually received reduce debt.", opts = { { 25, "25%" }, { 50, "50%" }, { 75, "75%" } } },
    { "e_inKindHold", "ECONOMIC", "DEBTS", "step", "Collect accepted goods within",
      "Game hours to collect an accepted offer: 2 to 12. Dock a ship with compatible cargo space at the station. After expiry the unpaid balance still stands.", fmt = function(v) return tostring(v).." H" end },
    { "e_loanOn", "ECONOMIC", "LOANS", "bool", "Loans",
      "A banker may lend you credits, from their house's reserve, against a schedule of installments - they decide the sum, the term, the"
      .. " rate and any pledge. OFF: nobody lends; loans you hold run on to their end." },
    { "e_loanWho", "ECONOMIC", "LOANS", "choice", "Who lends",
      "BANKS: the Teladi. BANKS AND SYNDICATE: Vigor's money-lenders too, at a price. ALL FRIENDLY REALMS: any realm that counts you a"
      .. " friend - never one sworn to you.", opts = { { 1, "BANKS" }, { 2, "BANKS AND SYNDICATE" }, { 3, "ALL FRIENDLY REALMS" } } },
    { "e_loanShare", "ECONOMIC", "LOANS", "step", "A lender risks at most",
      "The most one loan may take of a lender's reserve. Your standing with it caps the sum too, and no loan is over 50,000,000 Cr.",
      fmt = function(v) return tostring(v) .. "% OF ITS RESERVE" end },
    { "e_loanRate", "ECONOMIC", "LOANS", "choice", "Interest",
      "The rates a lender may charge a day: fair 4%, standard 8%, steep 15% - and Vigor's predatory 30%. LOW halves them; HIGH adds half"
      .. " again.", opts = { { 0.5, "LOW" }, { 1, "STANDARD" }, { 1.5, "HIGH" } } },
    { "e_loanTerm", "ECONOMIC", "LOANS", "choice", "Longest loan", "The longest term a lender may write: 12, 24 or 48 hours.",
      opts = { { 12, "12 HOURS" }, { 24, "24 HOURS" }, { 48, "48 HOURS" } } },
    { "e_loanPeriod", "ECONOMIC", "LOANS", "step", "Installment every", "How often an installment is taken from your account while a loan runs.",
      fmt = num("HOUR") },
    { "e_loanMisses", "ECONOMIC", "LOANS", "step", "Missed installments before default",
      "An installment you cannot pay is missed and added to the next. This many missed - or a pledged ship sold or stripped - and the"
      .. " loan is in default.", fmt = plain },
    { "e_loanMax", "ECONOMIC", "LOANS", "step", "Loans at once", "How many loans you may carry at once. A default not yet settled counts as one.",
      fmt = plain },
    { "e_loanDefault", "ECONOMIC", "LOANS", "choice", "On default, a lender may",
      "What your banker may decide when you default. LENIENT: new terms, time to pay, or a write-off. FIRM: also take your pledged ship,"
      .. " or demand another. HARSH: also post you as a debtor - their faction's standing with you falls until you repay.",
      opts = { { 1, "LENIENT" }, { 2, "FIRM" }, { 3, "HARSH" } } },
    { "e_loanHear", "ECONOMIC", "LOANS", "choice", "Who hears of a default",
      "Which lenders hold a default against you when you next ask them for credit. ITS FRIENDS TOO: the lender, and every realm that"
      .. " counts it a friend.", opts = { { 1, "THE LENDER" }, { 2, "ITS FRIENDS TOO" }, { 3, "EVERY LENDER" } } },
    { "e_loanLoss", "ECONOMIC", "LOANS", "step", "A written-off debt weighs on the lender for",
      "A debt a lender forgives keeps its reserve down while it fades, over this long.", fmt = num("HOUR") },
    -- #896 INSPECTIONS (aic_inspect.lua; the talk switch is MD's - md/conversations.xml reads it). S1 rows; the money rows wait for R-N6-9
    { "e_inspTalk", "ECONOMIC", "INSPECTIONS", "bool", "Talk your way through inspections",
      "When a patrol finds contraband on the ship you fly, you may talk to the officer. He decides: take the cargo, look the other"
      .. " way, or call it in. OFF: inspections run as they always have." },
    { "e_inspPatience", "ECONOMIC", "INSPECTIONS", "step", "An officer hears you out for",
      "How many of your lines an officer listens to before they rule.", fmt = num("LINE") },
    { "e_inspLookAway", "ECONOMIC", "INSPECTIONS", "bool", "Officers may look away",
      "An officer you talk round may have your cargo jettisoned and leave the crates for you. OFF: they have it jettisoned, or leave you"
      .. " to jettison it yourself." },
    { "e_inspSeize", "ECONOMIC", "INSPECTIONS", "bool", "Officers may call it in",
      "If you botch a bribe or a threat, or defy their ruling, an officer may call your ship in. OFF: the worst they can do is take the"
      .. " cargo." },
    -- #895 TRADE WAR (aic_tradewar.lua, S1): the enemy's shipping lanes as council facts; the other seven rows ship with their slices
    { "e_twRaids", "ECONOMIC", "TRADE WAR", "bool", "Raids on supply lines",
      "Realms at war learn where the enemy's freighters and miners run near their borders, and weigh it in council. OFF: they do"
      .. " not." },   -- S1 wording (what S1 does); the raid wording comes with S2's raids
    { "e_twReach", "ECONOMIC", "TRADE WAR", "choice", "Raiding reach", "How many jumps beyond its own space a realm's scouts watch the enemy's shipping.",
      opts = { { 1, "1 JUMP" }, { 2, "2 JUMPS" }, { 3, "3 JUMPS" } } },
    -- MILITARY
    { "m_confirm", "MILITARY", "ORDERS", "bool", "Confirm disband, scrap, release",
      "An order to disband, scrap, release or dismiss is held until you confirm it in your next line. OFF: it is carried out at once." },
    { "m_orderHints", "MILITARY", "ORDERS", "bool", "Recover omitted order quantities",
      "ON preserves explicit distances, ship counts and a single duration from your line when the officer leaves them out - and"
      .. " the time of a fresh plain patrol mission from the chain, also when it is handed down to the officer who carries it out."
      .. " OFF uses only the quantities in the"
      .. " officer's orders. Standing orders, and what the officer chooses themselves, always follow their interpretation." },
    { "m_orderNow", "MILITARY", "ORDERS", "bool", "Emphasize current orders in conversation",
      "Reminds your captains of their ship's current orders and readable hull/shield condition on each turn, so old conversation is less likely to outweigh"
      .. " what the ship is actually doing. OFF: the normal briefing remains; only an ended-order notice is emphasized." },
    -- CLAUDE (Codex paused) 629: the control for 621's errand line (aic_courier.lua CourierErrandLine)
    { "m_errand", "MILITARY", "ORDERS", "choice", "A matter you send to someone",
      "IS CARRIED: tell one of your captains to refer, relay or take a matter to someone and they are reminded it is done by a"
      .. " message they carry - to the officer above them when you mean their superior. AS THEY JUDGE: no reminder; the captain"
      .. " decides alone what your words call for, and you are still told when a promise had no order behind it.",
      opts = { { 1, "IS CARRIED" }, { 0, "AS THEY JUDGE" } } },
    -- CLAUDE 716: the native row for CODEX DEC-194 (couriers return to their post; md Toggles.$courierhome)
    { "m_courierHome", "MILITARY", "ORDERS", "choice", "When a courier is back",
      "RETURN TO POST: one of your own ships that carried a message and brought back the answer is sent back to the post it left,"
      .. " and its report says so. STAY WITH YOU: it stays where it reported to you and waits for your next order.",
      opts = { { 1, "RETURN TO POST" }, { 0, "STAY WITH YOU" } } },
    { "m_orderRecovery", "MILITARY", "ORDERS", "bool", "Recover omitted commands",
      "OFF by default: when the officer returns no explicit order, existing ship orders stay unchanged. ON: recover omitted"
      .. " commands from your words, including messages and searches. This can interpret quoted instructions as commands."
      .. " Recovering omitted quantities is a separate setting; previously held orders still use their confirmation." },
    { "m_refuseOpen", "MILITARY", "ORDERS", "bool", "Officers may refuse an order openly",
      "An officer can give an explicit refusal, which is shown to you and recorded. When command recovery is ON, the refusal"
      .. " also stops recovery from your words. OFF: no refusal record or recovery guard; omitted commands still stay omitted"
      .. " unless Recover omitted commands is ON." },
    { "m_manualNeed", "MILITARY", "ORDERS", "bool", "Captains briefed on the orders a turn needs",
      "Whenever you might be giving an order, in any words, your captains get the whole orders manual. A greeting or a plain"
      .. " question gets a short one: every order there is, with the detailed rules only for what you asked about."
      .. " OFF: the whole manual on every turn." },
    { "m_manualMeaning", "MILITARY", "ORDERS", "bool", "Captains read an order by its meaning",
      "When you might be giving an order, your captain gets the rules every order uses and the ones nearest what you mean,"
      .. " in whatever words you use - not the whole manual. Works with the row above ON. OFF: the whole manual, as before." },
    { "m_sitrepWindow", "MILITARY", "ORDERS", "choice", "A consolidated SITREP gathers for",
      "How long a commander collects their officers' reports before their one consolidated SITREP goes up the chain.",
      opts = { { 300, "5 MIN" }, { 420, "7 MIN" }, { 900, "15 MIN" }, { 1800, "30 MIN" } } },
    { "m_authChain", "MILITARY", "ORDERS", "choice", "Officers command by",
      "THE CORPS CHAIN: a commander may task the officers seated under them on the CORPS board, as well as their own fleet."
      .. " VANILLA FLEET: only the ships of their own fleet, as before.", opts = { { 1, "THE CORPS CHAIN" }, { 0, "VANILLA FLEET" } } },
    { "m_authMission", "MILITARY", "ORDERS", "choice", "A task for a seated officer is",
      "THEIR MISSION: an officer who commands others - ships in their fleet, or officers seated under them on the CORPS board - plans"
      .. " it themselves and tasks them; one with no one under them is simply ordered. YOUR ORDERS: it goes straight to that"
      .. " officer's ship.", opts = { { 1, "THEIR MISSION" }, { 0, "YOUR ORDERS" } } },
    -- CLAUDE RELIEF-1 rows (agreed 2026-11-17 on the RELIEF-1 page; keys and ranges in Codex's aic_tune_codex.lua:
    -- m_reliefWithdraw -> reliefwithdraw 1, m_reliefThreat -> reliefthreat 1, m_reliefHull -> reliefhull 40 (20-70 by 5),
    -- m_reliefShield -> reliefshield 35 (0-70 by 5)). Inserted after m_authMission in MILITARY > ORDERS.
    { "m_reliefWithdraw", "MILITARY", "ORDERS", "bool", "Withdraw when badly hurt",
      "ON: a ship on an order of its own - never one you gave it - breaks off when its hull or shields fall below the two lines"
      .. " below, or when a station's guns open on it, and goes for repair or resupply. OFF: it fights on until you or its"
      .. " commander say otherwise; Standing orders: self-defence still applies." },
    { "m_reliefThreat", "MILITARY", "ORDERS", "bool", "Keep small craft off station defences",
      "ON: an officer will not send a fighter or light ship against a known armed station or a capital ship's guns, and tells you"
      .. " why; say it again - \"that is an order\" - and that one order goes. OFF: the order goes out as given." },
    { "m_reliefHull", "MILITARY", "ORDERS", "step", "Break off at hull",
      "With Withdraw when badly hurt ON: the hull level at which a ship breaks off. A seasoned, steady pilot holds on a little"
      .. " longer, a shaken one goes a little sooner (up to 5 points either way).",
      fmt = function(v) return tostring(v) .. "% HULL" end },
    { "m_reliefShield", "MILITARY", "ORDERS", "step", "Break off at shield",
      "With Withdraw when badly hurt ON: the shield level at which a ship breaks off; 0% means shields alone never send it home.",
      fmt = function(v) return tostring(v) .. "% SHIELD" end },
    -- END CLAUDE RELIEF-1 rows
    -- GEMINI SPEC-CARRIER-STANDOFF-1 (AGENT-WAYS 1-line anchor for Codex aic_rows_codex.lua ["CARR1"] row)
    { codex = "CARR1" },
    { "m_reform", "MILITARY", "ORDERS", "choice", "Officers re-form fleets for an order",
      "RE-FORM: when an officer orders a ship the CORPS board puts under them but which flies in another commander's fleet - or their"
      .. " own ship, to carry out their orders - the ship leaves that fleet for the order, so the other fleet cannot pull it away -"
      .. " you are told, and it rejoins when the order ends. The same goes for a ship of the officer's own wing that you name and"
      .. " send off alone (\"send only the Asp on patrol\"); an order to the whole wing keeps it together. Never a ship you tasked"
      .. " yourself, never out of the fleet of the ship"
      .. " you fly. ASK EACH TIME: your order waits for your word - \"confirm re-form\" or \"keep the fleet\" - and an officer's"
      .. " own orders never re-form a fleet. NEVER: the ship stays in its fleet and may be pulled away.",
      opts = { { 1, "RE-FORM" }, { 2, "ASK EACH TIME" }, { 0, "NEVER" } } },
    { "m_reformKeep", "MILITARY", "ORDERS", "bool", "A re-formed ship stays where the order put it",
      "ON: when the order ends the ship stays out of its old fleet. OFF: it rejoins its old fleet, as it flew before." },
    { "m_resume", "MILITARY", "ORDERS", "bool", "An order survives the ship defending itself",
      "ON: when a ship on one of your orders is shot at, its own 'when attacked' behaviour (set per ship) fights first and the order"
      .. " carries on after - it is not counted as ended, and a ship taken out of its fleet for it stays out until it really ends."
      .. " OFF: the fight is counted as the order's end, as before." },
    { "m_contactFrom", "MILITARY", "ORDERS", "bool", "Contact reports come from the commander",
      "ON: a contact, loss or FRAGO report comes from the senior officer over the ships in contact, by rank and unit; the ship"
      .. " nearest safety still carries it. OFF: the ship in contact reports itself, as before." },
    -- CLAUDE (Codex paused) 576 (live 574: a picket order died two officers down and nobody said so)
    { "m_stall", "MILITARY", "ORDERS", "choice", "What became of a mission handed down",
      "When a mission goes down the chain, the officers above learn what the officer who got it did - the orders they gave, or that"
      .. " they gave none - so an officer you ask can tell you. TOLD WHEN IT STALLS: also, an officer who gives no order for it tells"
      .. " you at once, in their own words. THE CHAIN KNOWS: no message; you learn it when you ask. NOBODY IS TOLD: as before.",
      opts = { { 2, "TOLD WHEN IT STALLS" }, { 1, "THE CHAIN KNOWS" }, { 0, "NOBODY IS TOLD" } } },
    -- CLAUDE (Codex paused) 587 RANK-STYLE-1 part 2 (Ken 2026-11-12: "the officer in charge of that Lt Cmdr has no idea what the Lt Cmdr is doing")
    { "m_bypass", "MILITARY", "ORDERS", "choice", "When you order an officer over their superior's head",
      "You hail an officer and order them yourself, and they have a superior in the Corps. TOLD, MAY SPEAK UP: the superior keeps a"
      .. " record of what you ordered, in your words, and may say so to you in their own voice - by their character, and not every"
      .. " time. TOLD: the record only. NOT TOLD: they see only that the ship carries your order, as before. Nobody thinks less of you"
      .. " for it. Either way the Corps counts, for each officer, the orders carried down their chain and the orders given around them.",
      opts = { { 2, "TOLD, MAY SPEAK UP" }, { 1, "TOLD" }, { 0, "NOT TOLD" } } },
    -- CLAUDE (Codex paused) 571 LOSS-ARC-1 beat 1 (Ken 2026-11-12: "how does my faction, my officers ... experience that loss")
    { "m_lossCall", "MILITARY", "ORDERS", "choice", "A loss with a survivor is told by",
      "When a ship of yours is lost and its officer is alive in a space suit. ONE CALL: your senior officer tells you what"
      .. " was lost, who is adrift and where, what was there and which ships of yours are there now - and asks whether to send a ship in,"
      .. " and which. You answer in the conversation. It arrives as 'Officers report by' says. SEPARATE NOTICES: the adrift notice by"
      .. " itself, as before. Beyond your comms the notices are always separate. ONE CALL also means the rescue answers once: the"
      .. " captain who went reports who is aboard and who was not reached, and tells you if he stops picking up with people still adrift.",
      opts = { { 1, "ONE CALL" }, { 0, "SEPARATE NOTICES" } } },
    { "m_rescue", "MILITARY", "ORDERS", "choice", "Rescue our people",   -- CLAUDE RELIEF-3 pairing (Codex's Toggles.$rescue, m_rescue)
      "When a ship of yours is lost and its officer is alive in a space suit. AUTOMATIC: the duty officer sends the nearest free"
      .. " ship of yours in that sector that can take a suit aboard - a working dock and room aboard - when no enemy is close to the"
      .. " suit, and you are told it is on its way. ASK ME: the call names the one ship that can go and asks you; it goes only if you"
      .. " say yes. OFF: nobody is sent unless you order it, as before.",
      opts = { { 0, "OFF" }, { 1, "ASK ME" }, { 2, "AUTOMATIC" } } },
    -- CLAUDE (Codex paused) 616 UI-CANVAS-19 (Ken 2026-11-12)
    { "m_memorial", "MILITARY", "OFFICERS", "choice", "The memorial shows",
      "LOSS FILES: CORPS > MEMORIAL keeps each lost ship as one story - where and to whom she was lost, who told you, the order"
      .. " she flew and the hearing on it, what your officers took from it, and who was aboard. NAMES ONLY: the list of the fallen,"
      .. " as before.",
      opts = { { 1, "LOSS FILES" }, { 0, "NAMES ONLY" } } },
    -- CLAUDE (Codex paused) 568 LOSS-ARC-1 beat 3 (Ken 2026-11-12: "what does the mod learn from the ship loss")
    { "m_lossWarn", "MILITARY", "ORDERS", "choice", "Officers remember where ships were lost",
      "When an officer plans, they are told the sectors where a ship of yours was lost lately, and to keep a lone ship out of them"
      .. " unless the mission needs it - go around, go in company, or keep clear. How long a loss is remembered: 12 HOURS, 3 HOURS"
      .. " or 48 HOURS of game time. OFF: they plan as before. The game still chooses the route between sectors.",
      opts = { { 12, "12 HOURS" }, { 3, "3 HOURS" }, { 48, "48 HOURS" }, { 0, "OFF" } } },
    { "m_reportChain", "MILITARY", "ORDERS", "bool", "Reports follow the corps chain",
      "ON: an officer reports to the officer seated above them - the one their orders come from - who folds it into their own report;"
      .. " only the top of each chain reports to you. OFF: reports follow the ships' fleet tree, as before." },
    -- CLAUDE DEC-233 / QOL-NOTIFY-1 (Ken 2026-11-21 approved; Codex's binding in aic_tune_codex.lua): routine order results
    { "m_routineResults", "MILITARY", "ORDERS", "choice", "Routine order results",
      "IN THE SITREP: when a routine order simply finishes as given - a patrol ended, a ship arrived - it goes into the next situation"
      .. " report instead of a message of its own, so your messages are the ones that need you. ONE BY ONE: every result arrives as"
      .. " its own message, as before. A failure, a refusal or a loss is never folded away.",
      opts = { { 1, "IN THE SITREP" }, { 0, "ONE BY ONE" } } },
    -- CLAUDE DEC-234 (Ken 2026-11-21 approved the QoL wave; Codex's binding in aic_tune_codex.lua, PLAN_REVIEW_BRIEFING)
    { "m_reviewBriefing", "MILITARY", "ORDERS", "choice", "Plan reviews brief officers with",
      "CHANGES SINCE LAST REVIEW: when an officer reviews his plan he is told what changed since his last answered review - new"
      .. " orders, losses, receipts, contacts - and keeps his standing picture, so reviews are shorter and cheaper. FULL BRIEFING:"
      .. " every review restates everything, as before. New orders, losses and failed steps always reach him either way.",
      opts = { { 1, "CHANGES SINCE LAST REVIEW" }, { 0, "FULL BRIEFING" } } },
    { "m_manualMeaningNew", "MILITARY", "ORDERS", "bool", "Captains new to you read an order by its meaning",
      "A captain you have barely spoken to reads your order by its meaning too - one small extra request on a turn that may be"
      .. " an order. Works with the row above ON. OFF: a captain new to you gets the whole manual, as before." },
    { "m_questions", "MILITARY", "ORDERS", "choice", "Questions after orders",
      "Given orders, an officer may ask questions first - up to three, more the more skilled they are, in their own character."
      .. " OFF: they acknowledge and ask nothing.", opts = { { 0, "OFF" }, { 1, "BY SKILL" } } },
    { "m_reportBy", "MILITARY", "ORDERS", "choice", "Officers report by",
      "MESSAGE: a report reaches your messages, with a button to the officer's ship. INCOMING CALL: the officer hails you, and the"
      .. " report is their opening line when you answer.", opts = { { 0, "MESSAGE" }, { 1, "INCOMING CALL" } } },
    { "m_mandate", "MILITARY", "ORDERS", "choice", "Officers question missions",
      "OBJECT: an officer given a mission they think wrong says so once - and still carries it out. REVIEW: after two hours they also ask"
      .. " whether it still fits. OFF: they never question one.", opts = { { 0, "OFF" }, { 1, "OBJECT ONLY" }, { 2, "OBJECT AND REVIEW" } } },
    { "m_actAlone", "MILITARY", "OFFICERS", "bool", "Bold officers act on their own",
      "An officer whose confidence is high and morale steady may act on their own judgement where their orders leave a gap. OFF: every"
      .. " officer waits for your word." },
    { "m_fx", "MILITARY", "OFFICERS", "bool", "Officers learn by doing",
      "The time a ship spends on a task you or your officers gave it trains its pilot in the skill that task uses: escort,"
      .. " patrol and fighting train piloting; trade and mining, management; resupply, engineering; boarding, boarding."
      .. " A new star is announced. OFF: they learn only from seminars, as in the base game." },
    { "m_fxRate", "MILITARY", "OFFICERS", "step", "How fast they learn",
      "An hour on task is one skill point at 1 (a star is three); at 2, half an hour; at 4, a quarter of an hour.", fmt = function(v) return tostring(v) .. "x" end },
    { "m_fxCap", "MILITARY", "OFFICERS", "step", "Most learned in a day",
      "The most skill points one officer can gain in a day, however long their duty.", fmt = num("POINT") },
    { "m_fxNote", "MILITARY", "OFFICERS", "bool", "Announce a new star",
      "When an officer earns a new star in a skill, you hear of it. OFF: it shows in their file only." },
    { "m_fxHold", "MILITARY", "OFFICERS", "bool", "A standing watch counts half",
      "ON: holding position, the least demanding duty, teaches at half the rate. OFF: every minute on task counts the same." },
    -- EXAM-1 (Ken 2026-11-06): the officer's exam and its replay (aic_exam.lua; CORPS > EXAMS)
    { "m_exam", "MILITARY", "OFFICERS", "bool", "Officer exams",
      "ON: from an officer's file in the chain (EXAM) you can set them the convoy escort exam - six orders against the examiner's"
      .. " hidden raiders, each thought through as themselves, with their temperament and the doctrine they hold - and each order names"
      .. " the doctrine it applies. Every order, what they were thinking and the examiner's marks are kept to replay under CORPS,"
      .. " SCHOOL, where RE-SIT puts them through the same chart again; they remember it, so you can ask them about it. An exam"
      .. " draws on the officers' share of the thinking budget, three turns to a sitting. OFF: no exam can be"
      .. " set and one under way stops at its next turn; the record stays to review." },
    { "m_examPass", "MILITARY", "OFFICERS", "choice", "Exam pass mark",
      "The total out of 100 an officer needs to pass, with the convoy home: the convoy is worth 40, the raiders 20 and the"
      .. " soundness of their orders 40.", opts = { { 60, "60" }, { 70, "70" }, { 50, "50" } } },
    { "m_examKeep", "MILITARY", "OFFICERS", "choice", "Exams kept per officer",
      "How many of each officer's exams are kept to replay under CORPS, SCHOOL; the oldest goes first.",
      opts = { { 5, "5" }, { 10, "10" } } },
    -- EXAM-1 S2 (Ken 2026-11-07 "I approve your recommendations"): the head of school's review and lesson (aic_school.lua)
    { "m_schoolReview", "MILITARY", "OFFICERS", "bool", "The head of school's review",
      "ON: when an exam ends, the head of school (appointed under CORPS, SCHOOL) reads it - every order, what it did and what the"
      .. " officer was thinking - and writes a review and ONE lesson: a general rule the officer then holds as doctrine learned at the"
      .. " fleet school. RE-SIT the same chart shows whether it changes their orders. One of the officers' thinking calls per exam."
      .. " OFF: no review and no lesson; exams are still marked and kept." },
    -- CLAUDE EXAM-2 S1b (Ken 2026-11-07 approved the battle exam): which exam a new sitting uses (a re-sit keeps its own)
    { "m_examKind", "MILITARY", "OFFICERS", "choice", "The exam",
      "THE BATTLE MAP: a new battle every exam - a convoy to escort across one 100 km square while the enemy (Xenon or pirates) comes"
      .. " through a gate, scout first, then the pack, then the main body. Orders come as SMESC; the officer sees only what radar shows"
      .. " (40 km a ship, 30 km a satellite) and gives each ship an order every 2 minutes. THE CLASSIC GRID: the 6x6 chart with two"
      .. " hidden raiders.", opts = { { 1, "THE BATTLE MAP" }, { 2, "THE CLASSIC GRID" } } },
    -- CLAUDE EXAM-2 S1d (Ken 2026-11-07: "any questions ... then they add their answers into their plan")
    { "m_examPrep", "MILITARY", "OFFICERS", "choice", "Before the battle",
      "QUESTIONS AND A PLAN: the battle exam's order leaves out two or three details, as a real order group does; the officer may ask"
      .. " their commander up to three questions, then writes how they will carry it out - phase by phase, ship by ship - and sees that"
      .. " plan every turn. It is marked (10 of the 100). STRAIGHT TO BATTLE: the full order, no questions, no plan.",
      opts = { { 1, "QUESTIONS AND A PLAN" }, { 2, "STRAIGHT TO BATTLE" } } },
    -- EXAM-1 S4a (Ken 2026-11-07 SCHOOL-ORDER "yes"; "retake the same exam ... the next exam is not the same"): the course (aic_school_course.lua)
    { "m_schoolPlaces", "MILITARY", "OFFICERS", "choice", "Places in the school",
      "How many officers may take a course at once (enrol them under CORPS, SCHOOL from their file). A serving officer leaves their"
      .. " post for the course - the senior officer under them holds it acting and their ship docks at your HQ - and returns when it"
      .. " ends. Their exams still run one at a time.", opts = { { 1, "1" }, { 2, "2" }, { 3, "3" } } },
    { "m_schoolExams", "MILITARY", "OFFICERS", "choice", "Exams in a course",
      "How many different exams a course holds, each on a new chart they have never seen. All passed: they graduate; any failed:"
      .. " they fail the course. Each exam is a sitting of the officers' thinking calls.", opts = { { 2, "2" }, { 3, "3" }, { 4, "4" } } },
    { "m_schoolAttempts", "MILITARY", "OFFICERS", "choice", "Attempts at each exam",
      "How many times an officer may sit the same exam: a failed attempt is reviewed by the head of school, who teaches a lesson, and"
      .. " re-sat on the same chart to see whether they learned. Still failed after the last attempt, the exam is failed. Without a"
      .. " lesson there is no re-sit. Six attempts can cost about twice the thinking of three.", opts = { { 3, "3" }, { 6, "6" }, { 2, "2" } } },
    { "m_proteges", "MILITARY", "OFFICERS", "step", "Proteges per mentor",
      "How many junior officers one senior officer may mentor at a time. OFF: no new mentorships.", fmt = offOr(plain) },
    { "m_promoRegs", "MILITARY", "PROMOTIONS", "bool", "Promotions follow the regulations",
      "A rank needs the record the regulations ask for it - service, time in rank, honours; short of it, the promotion is withheld,"
      .. " unless you make it a field promotion and they hold the rank acting. OFF: a promotion you give stands at once, whatever their"
      .. " record; an open billet is still needed while Career requirements are ON. Officers promoting each other always go by merit." },
    { "m_armament", "MILITARY", "ORDERS", "choice", "Weapon readiness briefings",
      "COUNTS: officers see fitted and operational weapons and turrets. MISSION DETAIL: also their actual equipment, range and weapon roles,"
      .. " to assess suitability for the mission. OFF omits these extra briefings; existing combat and order rules still apply.",
      opts = { { 0, "OFF" }, { 1, "COUNTS" }, { 2, "MISSION DETAIL" } } },
    -- Claude / the row for CODEX DEC77 (Ken ruled A, 2026-11-03): what a revoked mission takes with it (aic_mission_family.xml)
    { "m_childEnd", "MILITARY", "ORDERS", "choice", "When a mission is revoked",
      "END WITH IT: the missions your officers planned under it end too, and the orders they gave for them are withdrawn."
      .. " STOP PLANNING: nothing new is planned under it; orders already given run their course. CARRY ON: the missions"
      .. " under it go on by themselves.",
      opts = { { 2, "END WITH IT" }, { 1, "STOP PLANNING" }, { 0, "CARRY ON" } } },
    -- Claude / the rows for CODEX SPEC754 command grounding (Ken approved 2026-11-03: bounded competence, area defence, the whole
    -- character sheet in command prompts): aic_doctrine.lua COMMAND_CONTEXT
    { "m_commandExperience", "MILITARY", "ORDERS", "bool", "Command character records",
      "ON: an officer plans and reports from their own record - their real training (piloting, management, morale, engineering,"
      .. " boarding) and how they stand with you (trust, fear, resentment, their bond, any lie you caught them in) - so a green or"
      .. " resentful officer commands like one; the dice still decide. OFF: the briefing without them." },
    { "m_areaDefenceGuidance", "MILITARY", "ORDERS", "bool", "Point-defence guidance",
      "ON: when an officer plans, defending a known point is one of the choices - a station, or where the ship stands - weapons free"
      .. " on any hostile within a radius they set (the game's Attack targets in range). OFF: they plan without it; you can still order it." },
    -- Claude / Codex order precedence (Ken 2026-11-03 18:27)
    -- Claude / the rows for CODEX DEC98 ORDERS-BREADTH (Ken 2026-11-06 "consider it decided"): aic_operations.lua OP_CFG.menu,
    -- md Toggles.$oprelay
    { "m_missionMenu", "MILITARY", "ORDERS", "choice", "Officers' mission menu",
      "FULL: officers may plan every mission the fleet can fly - recon, escort and convoy, defend, timed waypoints and the rest -"
      .. " each with its own sign that it is done. PATROL AND ATTACK ONLY: the short menu, as before.",
      opts = { { 1, "FULL" }, { 0, "PATROL AND ATTACK ONLY" } } },
    { "m_orderRelay", "MILITARY", "ORDERS", "choice", "Orders between elements",
      "BY COURIER: an operation's written orders travel to each element aboard a real ship - they take time, and a courier lost on the"
      .. " way loses them. BY COMMS: they arrive at once.",
      opts = { { 1, "BY COURIER" }, { 0, "BY COMMS" } } },
    -- BEGIN GEMINI OPCHAIN-1 (AGENT-WAYS 1-line anchor for Codex aic_rows_codex.lua ["OPCHAIN"] row)
    { codex = "OPCHAIN" },
    -- END GEMINI OPCHAIN-1
    -- BEGIN GEMINI SPEC-SURRENDER-1 (AGENT-WAYS 1-line anchor for Codex aic_rows_codex.lua ["SURR1"] row)
    { codex = "SURR1" },
    -- END GEMINI SPEC-SURRENDER-1
    -- BEGIN GEMINI SPEC-ARTOFWAR-1 S2 (AGENT-WAYS 1-line anchor for Codex aic_rows_codex.lua ["ARTOFWAR1"] row)
    { codex = "ARTOFWAR1" },
    -- END GEMINI SPEC-ARTOFWAR-1 S2
    { "m_chainConsult", "MILITARY", "ORDERS", "choice", "Officers take a matter to each other",   -- CLAUDE CHAIN-ORDERS-1 (Codex's Toggles.$chainconsult, Ken 2026-11-14 A)
      "When you tell an officer to put a question to another officer and come back to you. BY COMMS WHEN IN RANGE: within comms"
      .. " range they ask at once and the officer you spoke to calls you back with the answer; out of range a ship carries the"
      .. " question. ALWAYS BY COURIER: a ship always carries it - it takes time, and a courier lost on the way loses it. NEVER:"
      .. " they do not consult each other for you; give each officer the order yourself.",
      opts = { { 1, "BY COMMS WHEN IN RANGE" }, { 2, "ALWAYS BY COURIER" }, { 0, "NEVER" } } },
    -- CLAUDE RECON-BEYOND-1 (pasted by Codex)
    { "m_gateRoutes", "MILITARY", "ORDERS", "choice", "Orders beyond a known gate",
      "ALLOWED: you can send a captain through a gate you know into a sector you have not seen. Name a gate or ask for the sector beyond a charted departure sector with one known route. KNOWN SECTORS ONLY: orders name only sectors you already know, as before.",
      opts = { { 1, "ALLOWED" }, { 0, "KNOWN SECTORS ONLY" } } },
    { "m_orderPriority", "MILITARY", "ORDERS", "choice", "Which orders take precedence",
      "NEWER MISSIONS: a newer mission from the chain may replace an older ordinary task you gave a ship directly - unless you"
      .. " made that order standing. A later direct order of yours, a standing restriction, work that cannot be traced, a ship"
      .. " defending itself and paid work are never replaced; an officer who cannot tell reports the conflict up the chain."
      .. " DIRECT PLAYER ORDERS: every order you gave a ship directly stands until you change it.",
      opts = { { 1, "NEWER MISSIONS" }, { 0, "DIRECT PLAYER ORDERS" } } },
    -- CLAUDE RELIEF-2 cadence row (agreed 2026-11-17 on the plan-review record; Codex binding m_planReview -> MD planmaterial,
    -- 1 WHEN IT MATTERS default, 0 EVERY CHANGE). Lands only together with Codex's cadence packet (it carries the binding).
    { "m_squadronOrders", "MILITARY", "ORDERS", "bool", "Officers command their own wing",   -- CLAUDE RELIEF-7 pairing (Codex's A.SQUADRON_ORDERS, aic_uix.lua)
      "ON: when you give an officer a plain order for the wing under them - hold position, follow the officer or a named ship,"
      .. " pull back, or return to a known station - it is written down exactly as you said it, and the officer carries out that"
      .. " order or tells you why not. OFF: as before - the officer reads your words and decides which orders to give." },
    -- CODEX RELIEF2 AGENT-WAYS: in-world help copy only; setting and behavior unchanged.
    { "m_planReview", "MILITARY", "ORDERS", "choice", "How often commanders re-plan",
      "WHEN IT MATTERS: a commander re-plans when an order ends, contact changes or a threshold is crossed - fewer reviews, the"
      .. " same decisions where it counts. EVERY CHANGE: also on each idle/busy change (more frequent reviews).",
      opts = { { 1, "WHEN IT MATTERS" }, { 0, "EVERY CHANGE" } } },
    { "m_playbook", "MILITARY", "ORDERS", "choice", "How operations advance",   -- CLAUDE 771 PLAYBOOK-1 (Codex's MD, md/aic_playbook.xml)
      "BY PLAYBOOK: a captain who has been given a playbook carries it out himself - when he is hit below the shield level he was"
      .. " given, he breaks for the friendly station he was told, and reports when he is safely docked. BY PLAN REVIEW: no playbook"
      .. " is taken on; commanders decide each turn as before.",
      opts = { { 0, "BY PLAN REVIEW" }, { 1, "BY PLAYBOOK" } } },
    { "m_engageReflex", "MILITARY", "ORDERS", "choice", "When raiders come in range",   -- CLAUDE 776 RELIEF-24 ENGAGE-REFLEX (Codex's Toggles.$engagereflex)
      "BY STANDING ORDERS: a ship that sees raiders within reach acts at once on the orders it already has - its current order first,"
      .. " then its rules of engagement, then its branch's doctrine (an offensive branch goes in, a defensive one returns fire only when"
      .. " fired on) - and the captain reports which order was followed. A ship told to hold fire or already withdrawing is never sent in."
      .. " ASK THE CAPTAIN: as before - the captain is asked and decides, which takes longer; raiders can be out of reach by then.",
      opts = { { 0, "ASK THE CAPTAIN" }, { 1, "BY STANDING ORDERS" } } },
    { codex = "TRAFFIC2" }, -- CLAUDE 925: TRAFFIC-CONTROL-1 'Stopped captains talk back' (rows in aic_rows_codex.lua)
    -- Claude / the rows for CODEX CAREERS-1 (Ken 2026-11-07: "the chain of command up to a certain rank needs to be promoting their
    -- officers ... not flag officers"): A.CAREER_CFG.promoCap / promoParade, read by aic_career.lua
    -- CLAUDE NCM-1 pairing (Ken 2026-11-07 NCM-1; Codex's keys in aic_tune_codex.lua, activation in aic_corps.lua once both rows exist)
    { "m_ncmCrew", "MILITARY", "PERSONNEL", "choice", "Small-craft pilots serve as",
      "NON-COMMISSIONED MEMBERS: the pilots of fighters and other small craft are enlisted, ranked from their own record (Private to"
      .. " Sergeant), and their records and honours are kept; officers command the ships of corvette size and up, and a pilot can still"
      .. " earn a commission. OFFICERS: every pilot is an officer, as before.",
      opts = { { 1, "NON-COMMISSIONED MEMBERS" }, { 0, "OFFICERS" } } },
    { "m_ncmNames", "MILITARY", "PERSONNEL", "choice", "Enlisted rank names",
      "MARINE: Private, Private First Class, Lance Corporal, Corporal, Sergeant. NAVY: Sailor Third Class, Sailor Second Class, Sailor"
      .. " First Class, Master Sailor, Petty Officer Second Class. Only the titles change - grades, records and authority stay the same.",
      opts = { { "marine", "MARINE" }, { "navy", "NAVY" } } },
    { "m_careerGates", "MILITARY", "CAREERS", "bool", "Career requirements",   -- CLAUDE 773 CAREER-GATES-OFF (Ken 2026-11-19; Codex's Toggles.$careergates)
      "ON: officers earn their way to a promotion - time in rank, merit and a vacant billet. OFF: promotion on merit alone - no time"
      .. " in rank and no waiting for a vacancy; officers still promote their own juniors through the chain. To waive merit for the"
      .. " promotions you give yourself, turn off 'Promotions follow the regulations' too. Either way the command"
      .. " structure holds: an officer's rank sets how many ships and wings they may command and which orders they may give." },
      -- Ken 2026-11-19: "still enforce the command structure" + "officers still need to promote each other but it would be based on merit"
    { "m_officerPromoCap", "MILITARY", "PROMOTIONS", "choice", "Officers may promote up to",
      "The Career Manager puts an officer whose record meets the regulations up for review to their commanding officer, who decides."
      .. " Up to this rank the CO's PROMOTE stands and is announced; above it the promotion comes to you in the Orders of the Day."
      .. " Never a commodore or flag rank. OFF: every promotion is yours.",
      opts = { { 0, "OFF" }, { 2, "LIEUTENANT COMMANDER" }, { 3, "COMMANDER" }, { 4, "CAPTAIN" } } },
    { "m_promoParade", "MILITARY", "PROMOTIONS", "choice", "Promotion parades",
      "Promotions your officers made are announced together at a parade, so the news reads as an occasion, not a trickle."
      .. " AS EACH IS MADE: each is announced at once.",
      opts = { { 4, "EVERY 4 HOURS" }, { 8, "EVERY 8 HOURS" }, { 0, "AS EACH IS MADE" } } },
    { "m_civPilots", "MILITARY", "PROMOTIONS", "choice", "Civilian pilots in promotion lists",   -- CLAUDE CORPS-RP-1 (Ken 2026-11-24)
      "Pilots of miners, traders and builder ships are civilians. SHOWN: they are offered for open seats like any pilot."
      .. " HIDDEN: the CORPS lists leave them out and say how many; they keep their ships, ranks and records.",
      opts = { { 1, "SHOWN" }, { 2, "HIDDEN" } } },
    { "m_civServe", "MILITARY", "PROMOTIONS", "choice", "Civilian pilots serve as",   -- CLAUDE CIVIL-CREW-1 (DEC-232, Ken 2026-11-21; Gemini cf8f8522)
      "Pilots of miners, traders and builder ships. OFFICERS: they hold officer ranks like any pilot. NON-COMMISSIONED: they serve in"
      .. " the enlisted grades and stay out of officer posts until they earn a commission. CIVILIAN CREW (default): no rank, no post, no place in"
      .. " the navy's chain - no medals, school or courts. Put in one of your fleets, they follow its commander. Only a pilot who takes a commission"
      .. " joins the navy. A ship that commands warships is never civilian. Your warship pilots never change.",
      opts = { { 1, "OFFICERS" }, { 2, "NON-COMMISSIONED" }, { 3, "CIVILIAN CREW" } } },
    { "m_merit", "MILITARY", "PROMOTIONS", "choice", "Earned merit",
      "When an officer has earned enough merit - missions completed, commendations - RECOMMEND: you hear it and grant the rank yourself."
      .. " PROMOTE OUTRIGHT: they take the next rank at once - if the regulations and an open billet allow it; if not, they are recommended.",
      opts = { { 0, "RECOMMEND" }, { 1, "PROMOTE OUTRIGHT" } } },
    { "m_meritN", "MILITARY", "PROMOTIONS", "step", "Merits per rank", "How much merit since their last rank earns the next.", fmt = plain },
    { "m_appoint", "MILITARY", "PROMOTIONS", "bool", "Appointment reviews",
      "When an officer takes a command as acting, the officer above it reviews the candidates and recommends one; you decide."
      .. " OFF: no review - you confirm or replace them yourself." },
    { "m_keepActing", "MILITARY", "PROMOTIONS", "step", "A seat you keep acting comes back after",
      "KEEP ACTING in the Orders of the Day settles an officer acting above their rank: they stay acting and the item leaves."
      .. " It returns when they can be promoted or confirmed, when another officer takes the seat, or after this many days."
      .. " OFF: only when something changes.", fmt = offOr(num("DAY")) },
    -- CLAUDE OVER-RANK-1 (Ken 2026-11-14, DEC-191)
    { "m_overRank", "MILITARY", "PROMOTIONS", "choice", "An officer who outranks their post",
      "An officer promoted while holding a lower post acting cannot be confirmed in it - one rank, one kind of command. THE ADMIRAL"
      .. " POSTS THEM: as soon as a command of their own rank is free, your second-in-command posts them there and tells you; until"
      .. " then they stay acting and are not listed as waiting on you. YOU POST THEM: the Orders of the Day offer the posting (CONFIRM"
      .. " ALL takes it too); nothing moves until you press it.",
      opts = { { 1, "THE ADMIRAL POSTS THEM" }, { 0, "YOU POST THEM" } } },
    -- CLAUDE (Codex paused) 580 RANK-STYLE-1 (Ken 2026-11-12)
    { "m_rankStyle", "MILITARY", "PROMOTIONS", "choice", "An acting officer is addressed as",
      "How your officers title someone who holds a post above their own rank. ACTING + POST RANK: 'Acting Captain Bolo Bo' - the"
      .. " post they hold, marked acting; their own rank stays on the record. OWN RANK: 'Lieutenant Bolo Bo', acting in the Captain"
      .. " post, as before. POST RANK: 'Captain Bolo Bo'. An officer acting in a post of their own rank keeps their own rank.",
      opts = { { 1, "ACTING + POST RANK" }, { 2, "OWN RANK" }, { 3, "POST RANK" } } },
    { "m_actingCmd", "MILITARY", "PROMOTIONS", "bool", "An acting appointment carries its post's command",
      "An officer holding a seat above their rank as ACTING holds that post in full while they hold it: an acting Lieutenant Commander"
      .. " commands their Element, knows what its post knows and decides under fire as its post. Pay, honours and promotion still go"
      .. " by their own rank. OFF: an officer commands, knows and decides only by their own rank." },
    { "m_rankOnce", "MILITARY", "PROMOTIONS", "bool", "An officer's rank is recorded once",
      "ON: each officer's rank is written down when they first appear in your corps (an officer already in a post: the rank their seat"
      .. " noted when they were posted) and changes only by promotion, reduction or a board - taking ships never raises it; their post"
      .. " gives them its authority. OFF: an officer with no rank on record reads the rank their fleet size implies, as before." },
    { "m_postScale", "MILITARY", "PROMOTIONS", "choice", "Ships a post commands",
      "How many ships each post may take under command besides its own. REGULATION: the written ladder (Element 2, Task Group 5,"
      .. " Squadron 12, Flotilla 24, Battle Group 40, Fleet 64). LARGER: half again. DOUBLE: twice. NO LIMIT: any number. A"
      .. " Lieutenant commands their own ship whatever this says.",
      opts = { { 1, "REGULATION" }, { 1.5, "LARGER" }, { 2, "DOUBLE" }, { 0, "NO LIMIT" } } },
    { "m_battlesKeep", "MILITARY", "HONOURS AND JUSTICE", "step", "Battles kept in the record",
      "How many named battles the record keeps; the oldest leave it first.", fmt = plain },
    { "m_boardLosses", "MILITARY", "HONOURS AND JUSTICE", "step", "Losses that convene a board",
      "A commander whose command loses this many ships in one action answers to a board of inquiry. OFF: no board for losses.",
      fmt = offOr(num("SHIP")) },
    -- CLAUDE (Codex paused) 572 LOSS-ARC-1 beat 2 (Ken 2026-11-12: "how does my faction, my officers ... experience that loss")
    { "m_lossBoard", "MILITARY", "HONOURS AND JUSTICE", "choice", "A ship lost on an officer's order",
      "When a ship is lost while flying a mission one of your officers gave it. A BOARD HEARS IT: the officer who gave the order"
      .. " answers to a board sat by their own superior - the order as given, what was in the sector, whether the ship was alone -"
      .. " and the finding reaches you; the officers serving under them know what was found. Your own orders are never heard."
      .. " NO HEARING: as before, only friendly fire and heavy losses in one action convene a board.",
      opts = { { 1, "A BOARD HEARS IT" }, { 0, "NO HEARING" } } },
    { "m_roeHits", "MILITARY", "HONOURS AND JUSTICE", "step", "Hits before friendly fire is an incident",
      "Your ship hitting a friend this many times becomes an incident on its captain's record.", fmt = num("HIT") },
    { "m_clearOn", "MILITARY", "OFFICERS", "bool", "Security clearances",
      "Every officer holds a clearance - BASIC, SECRET or TOP SECRET - that comes with their post, and knows only what it"
      .. " covers and their duties need. Secrets carry their marking. OFF: what someone knows follows their post alone, unmarked." },
    { "m_clearShow", "MILITARY", "OFFICERS", "bool", "Show recorded clearances",
      "Show the level actually held, its status and any pending higher clearance in the officer roster, file and dossier."
      .. " Unread records stay unknown. OFF hides these additions; it does not grant or revoke access." },
    { "m_clearDuties", "MILITARY", "OFFICERS", "bool", "Shared intelligence follows duties",
      "ON: shared intelligence reports reach an officer only within their clearance and the field their post needs. Reports with"
      .. " no stated field stay with leadership. What they already heard is kept. OFF: shared reports follow clearance alone."
      .. " Used when Security clearances is ON." },
    { codex = "CL3" }, -- CODEX CL3: ACKed military clearance anchor; row metadata owned by Codex.
    { "m_repClearance", "MILITARY", "OFFICERS", "choice", "A realm's representative speaks to",   -- CODEX DEC-117 (Codex's key, Claude's row)
      "POLITICAL SECRET: a realm's representative may tell you what their own SECRET clearance allows on political matters - its"
      .. " council's moves, its wars and its talks. LOGISTICS BASIC: they keep to logistics at BASIC, whatever their grade; their grade"
      .. " and what they know are kept.",
      opts = { { 1, "POLITICAL SECRET" }, { 0, "LOGISTICS BASIC" } } },
    { "m_clearForeign", "MILITARY", "OFFICERS", "choice", "Foreign security screening",
      "OFFICIAL INSIDERS: another service screens a higher clearance for its officers, including your contacts. Their old access"
      .. " remains until cleared; a sleeper may be caught. Outside spies keep their illicit reach. ALL AGENT RISES also screens"
      .. " outside agents seeking deeper reach. OFF restores unscreened foreign rises. Security clearances must be ON.",
      opts = { { 0, "OFF" }, { 1, "OFFICIAL INSIDERS" }, { 2, "ALL AGENT RISES" } } },
    { "m_clearMode", "MILITARY", "OFFICERS", "choice", "Who grants clearances",
      "When an officer's post needs a higher clearance. BY THE POST: they have it at once. A SECURITY OFFICER SCREENS: your sharpest"
      .. " investigator looks into their record first - they may be refused, and someone the other side has turned may be found out. YOU"
      .. " GRANT: they wait for your word (\"you are cleared for top secret\"). Until then they keep what they hold.",
      opts = { { 1, "BY THE POST" }, { 2, "A SECURITY OFFICER SCREENS" }, { 3, "YOU GRANT" } } },
    { "m_clearScreenH", "MILITARY", "OFFICERS", "choice", "A screening takes",
      "How long a security officer takes to screen an officer for a higher clearance.",
      opts = { { 2, "2 HOURS" }, { 6, "6 HOURS" }, { 12, "12 HOURS" }, { 24, "A DAY" } } },
    { "m_absentPass", "MILITARY", "OFFICERS", "bool", "A missing officer's command passes up",
      "ON: an officer who is missing - at no post, aboard no ship or station of yours - commands nothing while they are gone: their"
      .. " officers report to, and requests go to, the next officer above them who is present. Their post is held. OFF: their post"
      .. " still commands, as before - requests and reports wait on someone who is not there." },
    { "m_ordersPage", "MILITARY", "OFFICERS", "choice", "Orders of the Day per page",
      "How many decisions the CORPS board shows on each page. PREVIOUS and NEXT reach every waiting decision. Changing the page never issues an order.",
      opts = { { 5, "5 DECISIONS" }, { 10, "10 DECISIONS" }, { 20, "20 DECISIONS" } } },
    { "m_missingHold", "MILITARY", "OFFICERS", "choice", "A missing officer's post is held for",
      "How long the regulations hold a missing officer's post before it passes on - they are relieved, their senior officer takes it"
      .. " acting, and you are told. UNTIL THERE IS WORD: it is held for ever, as before.",
      opts = { { 3, "3 DAYS" }, { 7, "7 DAYS" }, { 1, "1 DAY" }, { 0, "UNTIL THERE IS WORD" } } },
    { "m_inherit", "MILITARY", "DOCTRINE", "step", "Doctrine passes down",
      "A lesson a commander adopts reaches the officers under them, this many levels down their chain. OFF: it stays with them.",
      fmt = offOr(num("LEVEL")) },
    { "m_opSend", "MILITARY", "DOCTRINE", "choice", "Operation order SEND",
      "DOCTRINE > OPERATION ORDER: SEND TO an officer opens his channel (he must be aboard one of your ships and in comms range) with"
      .. " your written order. INTO THE CHAT: the order waits in the box for you to read and press SEND. SENDS AT ONCE: it is sent"
      .. " the moment the channel opens. Either way he answers it as if you had typed it.",
      opts = { { 1, "INTO THE CHAT" }, { 2, "SENDS AT ONCE" } } },   -- CLAUDE #71
    { "m_docTrial", "MILITARY", "DOCTRINE", "bool", "Doctrine on trial",
      "Every lesson an officer holds is weighed against what their command won and lost while they held it; once it has cost more than it"
      .. " won, they raise it with you. OFF: no lesson is put in question." },
    { "m_distress", "MILITARY", "SUPPORT", "bool", "Distress calls",
      "A friendly ship or station under attack in your sector calls you for help; how it ends is the game's - saved, lost or gone."
      .. " OFF: no calls." },
    { "m_requests", "MILITARY", "SUPPORT", "step", "Requests to your commanders",
      "A governor's call for security goes to the senior officer in their sectors and up the chain; the top officer decides it. This is"
      .. " how many may wait before them. OFF: every request comes to you.", fmt = offOr(num("WAITING", "WAITING")) },
    -- #766e the front a leader may reinforce (aic_strategy.lua STRAT_REINFORCE), beside "Leaders reinforce the front"
    { "m_frontH", "MILITARY", "AI FORCES", "choice", "A front stays open",
      "How long after its last loss a place is still a war's front - a named battle there, or ships and stations lost there to the"
      .. " enemy. Past it, no leader is offered reserves for it.", opts = { { 12, "12 HOURS" }, { 24, "24 HOURS" }, { 48, "48 HOURS" } } },
    { "m_frontShips", "MILITARY", "AI FORCES", "choice", "Ships sent to a front",
      "The most spare warships one leader's decision sends to a front. Every quiet sector still keeps its garrison.",
      opts = { { 3, "3 SHIPS" }, { 6, "6 SHIPS" }, { 10, "10 SHIPS" } } },
    -- #84 the cost of the watch: every fighter of every realm at a council is many thousand ships to follow (ON by default since
    -- the #84 review: most of a war's losses are fighters - with them OFF the councils read 0 fronts)
    { "m_frontS", "MILITARY", "AI FORCES", "bool", "Fronts count fighter losses",
      "Fighters shot down count toward a war's front, beside lost warships, freighters and stations. Many thousand more ships to"
      .. " watch: heavier on a large galaxy. Takes hold within 10 minutes. OFF: only larger ships and stations." },
    -- BEGIN GEMINI SPEC-EMERGENCE-1 E5 (CLAUDE 972: moved to AI FORCES beside "AI commanders act on their own"; AGENT-WAYS 1-line anchor for Codex aic_rows_codex.lua ["OPORD1"] row)
    { codex = "OPORD1" },
    -- END GEMINI SPEC-EMERGENCE-1 E5
    { "m_npcAct", "MILITARY", "AI FORCES", "bool", "AI commanders act on their own",
      "A foreign commander with ships under them in your sector decides their own moves when there is something to decide."
      .. " OFF: they keep to their faction's ordinary behaviour." },
    { "m_ecoStayOut", "MILITARY", "AI FORCES", "bool", "Supply ships and miners stay out of the fight",
      "ON: a commander deciding on their own - an AI commander, or your officer reviewing their plan - never sends a resupply ship, a"
      .. " miner or a trader to attack or patrol, and an AI commander fights in their own sector unless enemies are known elsewhere;"
      .. " they are told which orders were refused. Your own orders are never touched. OFF: as before." },
    { "m_npcRefusalKeep", "MILITARY", "AI FORCES", "bool", "AI commanders keep refused orders on record",
      "ON: a commander remembers which orders could not be carried out, including after returning to a saved game."
      .. " OFF: those refusals stay in temporary memory only. The limits on their orders stay the same." },
    { "m_force", "MILITARY", "AI FORCES", "choice", "Threats backed by warships",
      "A faction's hard words may come with warships: a show of force toward the other side or, at war, a strike on a station - the"
      .. " dice decide whether the threat is real. SHOWS ONLY: no strikes. OFF: words only.",
      opts = { { 0, "OFF" }, { 1, "SHOWS ONLY" }, { 2, "SHOWS AND STRIKES" } } },
    { "m_forceShips", "MILITARY", "AI FORCES", "step", "Ships sent with a threat", "The most warships one show of force or strike sends.", fmt = num("SHIP") },
    { "m_defect", "MILITARY", "AI FORCES", "bool", "Foreign captains may defect",
      "A foreign captain you win over may choose to leave their faction and join your service aboard your ship; their own ship stays"
      .. " behind. OFF: they never come over." },
    { "m_enemyAgents", "MILITARY", "AI FORCES", "step", "Enemy agents working you",
      "How many agents each foreign power may run against you at once, besides its other networks. OFF: none.", fmt = offOr(plain) },
    { codex = "CM-PACE" },   -- CODEX rows: aic_rows_codex.lua (per-lane manifest)
    -- Claude / Codex AI realms' campaigns (Ken 2026-11-03 SPEC754-SLICE-1)
    { "m_campaignMode", "MILITARY", "AI FORCES", "choice", "AI realms' campaigns",
      "RECORDED: when a realm's council commits to a war aim, it becomes a named, classified campaign - its operations and missions"
      .. " are the fleets it really sends. Your agents and counter-intelligence can uncover it, and you see only what has been found"
      .. " out. OFF: nothing new is recorded; what you already learned is kept. The realms' fleets move as before either way.",
      opts = { { 1, "RECORDED" }, { 0, "OFF" } } },
    { codex = "DEC93" },   -- CODEX rows: aic_rows_codex.lua (per-lane manifest)
    -- POLITICAL
    { "p_offerTtl", "POLITICAL", "COUNCILS", "step", "An offer stands for",
      "How long an ultimatum, a peace offer or an offer of protection waits for its answer.",
      fmt = function(v) local h = math.floor((tonumber(v) or 0) / 3600); return h .. ((h == 1) and " HOUR" or " HOURS") end },
    { "p_amountMax", "POLITICAL", "COUNCILS", "step", "Largest sum a council names",
      "The most a council may demand in reparations (it never names less than 300,000 Cr).", fmt = cr },
    -- REP-PETITION (Ken 2026-11-06, ledger ref 119): a representative carries your request to his council as a recorded petition
    { "p_petition", "POLITICAL", "COUNCILS", "bool", "Petitions to a council",
      "ON: a realm's representative can carry your request to its council - that it offer peace to, ally with, break with, denounce,"
      .. " threaten, go to war with, or warn or lift a sanction on another realm - as a recorded petition, if he agrees to carry it."
      .. " The council reads it as your request and answers with its own moves; the representative calls you back with the answer."
      .. " Shown under INFLUENCE, OPEN BUSINESS. OFF: representatives carry no requests; a petition already before a council is no"
      .. " longer read." },
    { "p_petitionWhen", "POLITICAL", "COUNCILS", "choice", "A petition is answered",
      "AT THEIR NEXT SITTING: a petition calls its council to sit, as an answer owed to you (within the councils' usual pace). ONLY"
      .. " WHEN THEY SIT ANYWAY: it waits for a sitting something else calls. Either way it lapses after two days unanswered.",
      opts = { { 1, "AT THEIR NEXT SITTING" }, { 2, "ONLY WHEN THEY SIT ANYWAY" } } },
    { "p_petitionOpen", "POLITICAL", "COUNCILS", "choice", "Open petitions per realm",
      "How many of your petitions may wait on one realm's council at once.",
      opts = { { 1, "1" }, { 3, "3" } } },
    { "p_rivalDoc", "POLITICAL", "COUNCILS", "choice", "Rival doctrine visible",   -- CLAUDE #104 part 3 (DOCTRINE > OUR DOCTRINE)
      "THEIR DOCTRINE on the doctrine board: each realm's rules and the changes its council made. WITH INTEL: only a realm where"
      .. " your agent is in place, or whose council minutes you hold. ALWAYS: every realm, its rules read as a published code.",
      opts = { { 1, "WITH INTEL" }, { 2, "ALWAYS" } } },
    -- PETITION-CARRY-ODDS (Ken 2026-11-08): carrying is the easy step, their council the hard one; the roll stays (DEC-133)
    { "p_petitionCarry", "POLITICAL", "COUNCILS", "choice", "How readily a petition is carried",
      "Will a representative take your request to their council? The dice decide. BY STANDING: by your standing with their realm -"
      .. " allied 75%, friendly 60%, neutral 40%, unfriendly 20%, hostile 5%. HARDER: half those. AS ANY PERSUASION: as hard as talking"
      .. " them round on anything, your standing adding a little. Always up to +15% when what you ask suits their realm, and asking for"
      .. " the same thing again costs 10% each time. Carried is not granted: their council still decides.",
      opts = { { 1, "BY STANDING" }, { 2, "HARDER" }, { 3, "AS ANY PERSUASION" } } },
    -- DEC-159 / PASSIVE-GALAXY (1) (Ken 2026-11-08: "choosing to do nothing should have a consequence"): Codex's council and
    -- intelligence-chief brief (aic_strategy.lua / aic_spydecide.lua, binding in aic_tune_codex.lua); how often they sit is p_restless
    { "p_holdEvidence", "POLITICAL", "COUNCILS", "bool", "Weigh the cost of holding",
      "When a realm's council or its intelligence chief chose to do nothing, the next sitting is told what holding has cost since:"
      .. " warships lost, wars still running, pressure risen - and holding again needs a reason it has not given before. It may still"
      .. " hold; it decides. OFF: each sitting weighs only the moment, as before. How often they sit is \"How restless the galaxy is\"." },
    -- #904 R1/R3 realm conditions (aic_conditions.lua): war-weariness, the Bannerlord way
    { "p_warWeary", "POLITICAL", "COUNCILS", "bool", "War-weariness",
      "Each realm tires of war as it loses warships, shipyards and sectors and as its wars drag on - only a war with another realm"
      .. " that sits a council counts, not one with you, the Xenon, the Kha'ak or pirates. It carries that weariness into its next war"
      .. " and recovers in peace. Capital ships lost count only while \"Veterancy and battle honours\" keeps the battle record. Shown"
      .. " under INFLUENCE: WAR-WEARINESS on the board, or beside each realm under INFLUENCE, PRESSURES in CLASSIC. OFF: no realm keeps count; what each had is kept and picks up again when it"
      .. " is turned back on." },
    -- CLAUDE (Codex paused) 542 DEAD-WORLD E
    { "p_councilVoice", "POLITICAL", "COUNCILS", "choice", "A council speaks",
      "AS A PROCLAMATION: a council's public word is three to five sentences in its leader's voice, saying why; it reads the story of"
      .. " its open affairs before deciding; and when it holds, the record says who argued for acting and why they lost. BRIEFLY: one"
      .. " or two sentences, and a hold is recorded as no move made.",
      opts = { { 1, "AS A PROCLAMATION" }, { 0, "BRIEFLY" } } },
    { "p_councilBluff", "POLITICAL", "COUNCILS", "bool", "Councils may bluff",
      "ON: a realm's leadership may bluff in public - claim a strength it lacks, or hide one it has - as its character and the moment"
      .. " decide; what it really knows stays true, and an agent's report of its strength tells you the facts. OFF: its statements"
      .. " keep to the numbers." },
    { "p_bluffCall", "POLITICAL", "COUNCILS", "choice", "Bluffs can be called",
      "When a realm bluffs in public, the realm it answered can call it: press on, and if the bluffer then backs down or loses ground"
      .. " its boast is EXPOSED - in the news, and every council remembers whose threats proved hollow; if the other side backs off,"
      .. " the bluff WORKED. BY REALMS AND BY YOU: you call one too, by taking a sector from it or destroying its capital ships while"
      .. " the bluff stands. BY REALMS ONLY: only realms call. OFF: bluffs are never called.",
      opts = { { 2, "BY REALMS AND BY YOU" }, { 1, "BY REALMS ONLY" }, { 0, "OFF" } } },
    { "p_bluffJudge", "POLITICAL", "COUNCILS", "choice", "Bluffs are judged",
      "BY DEEDS: what the two realms then do decides it. BY INTEL ONLY: a bluff is exposed only when the realm it was aimed at gets"
      .. " its own agents' report on the bluffer - rarer, never wrong.",
      opts = { { 1, "BY DEEDS" }, { 2, "BY INTEL ONLY" } } },
    { "p_bluffWindow", "POLITICAL", "COUNCILS", "choice", "A bluff stands for",
      "How long a public bluff can be called before it is settled: uncalled, it WORKED; called and held, it HELD.",
      opts = { { 86400, "1 DAY" }, { 43200, "12 HOURS" }, { 172800, "2 DAYS" } } },
    { "p_councilMoves", "POLITICAL", "COUNCILS", "choice", "Council moves listed",
      "FULL: a council reads every move open to it on its own line. GROUPED: the moves that differ only by whom they are aimed at"
      .. " (denounce, offer peace, demand reparations, surrender) share one line; a move with reasons or terms of its own keeps its"
      .. " line. GROUPED makes each council's briefing shorter.", opts = { { 1, "FULL" }, { 2, "GROUPED" } } },
    { "p_blockade", "POLITICAL", "COUNCILS", "choice", "Realms blockade rich sectors",   -- CLAUDE build 995 (#179)
      "A council may close its richest sector - the best yield of the most precious ore or gas it holds: its own warships hold it and turn"
      .. " other realms' miners and freighters back home while one of them is there, for 12 hours or until it lifts it. The stopped realm"
      .. " resents it and may answer. Your ships are never stopped. SHUT OUT ANYONE: a greedy council may turn back even its allies."
      .. " RIVALS ONLY: allies always pass. OFF: no blockades, and any in force end.",
      opts = { { 2, "SHUT OUT ANYONE" }, { 1, "RIVALS ONLY" }, { 0, "OFF" } } },
    { "p_warWearyPace", "POLITICAL", "COUNCILS", "choice", "War-weariness pace",
      "How fast the length of a war tells on a realm, how fast old weariness fades while it fights on, and how fast peace restores"
      .. " it. NORMAL: a war's length tells in full after about 30 hours; SLOW takes twice as long, FAST half. A change of pace counts"
      .. " from then on.", opts = { { 0.5, "SLOW" }, { 1, "NORMAL" }, { 2, "FAST" } } },
    -- BEGIN GEMINI SPEC-COALITION-1 S0 (AGENT-WAYS 1-line anchor for aic_rows_codex.lua ["COALITION1"])
    { codex = "COALITION1" },
    -- END GEMINI SPEC-COALITION-1 S0
    { "p_talks", "POLITICAL", "DIPLOMACY", "bool", "Faction-to-faction talks",
      "When two factions fall into a dispute their leaders exchange statements that move their relations - four disputes at most."
      .. " OFF: no statements; open disputes close on their own." },
    -- CLAUDE PEACE-1 s2 (SPEC-PLAYER-PEACE-1, GH #45): a council may answer your offer of peace with its price (aic_peacepay.lua)
    { "p_peaceTerms", "POLITICAL", "DIPLOMACY", "bool", "Councils may ask you for reparations",
      "ON: when you offer peace to a realm at war with you, its council may accept only if you pay reparations - a sum it names."
      .. " The war goes on until you pay; tell any of their people you will pay and confirm it twice. Unpaid terms lapse after a day."
      .. " OFF: councils accept or refuse your offer. A sum you offered yourself is still yours to pay before the war ends." },
    -- CLAUDE PEACE-1 s3: peace with you is probation for a day (aic_peacepay.lua)
    -- CLAUDE SPEC-ALLY-DEFENCE-1 (Gemini 8005027a, aic_aid.lua): sworn protectors and Accord partners answer real attacks
    { "p_allyDef", "POLITICAL", "DIPLOMACY", "choice", "Allied defence",
      "SWORN & ACCORDS: when a realm sworn to you or an Accord partner is attacked, it calls on you to send warships - answering earns"
      .. " their trust, ignoring a loss is remembered. Your own sworn protector and Accord partners send real warships of theirs when you"
      .. " are attacked, if they can spare them, and tell you only once their ships are under way. SWORN ONLY: the same, without Accords."
      .. " OFF: nobody calls and nobody comes.",
      opts = { { 1, "SWORN & ACCORDS" }, { 2, "SWORN ONLY" }, { 0, "OFF" } } },
    { "p_ceasefire", "POLITICAL", "DIPLOMACY", "bool", "A ceasefire follows peace with you",
      "ON: when a realm makes peace with you, a ceasefire holds for a day. If your forces destroy its ships or stations before it"
      .. " ends, its leaders call it broken: the war resumes at once, the galaxy hears of it, and they will not hear of peace from"
      .. " you for two days. OFF: peace is peace from the start; a ship you destroy afterwards costs only what the game itself takes." },
    { "p_repar", "POLITICAL", "DIPLOMACY", "step", "Reparations installment",
      "With faction councils OFF, a war that ends in exhaustion leaves the weaker side paying three installments of this."
      .. " A council names its own sums.", fmt = cr },
    { "p_dynEvents", "POLITICAL", "DIPLOMACY", "choice", "Galaxy events",
      "News-worthy events drawn from the state of the galaxy - raids, scandals, strange signals - every few hours. RARE: half as often."
      .. " OFF: none.", opts = { { 0, "OFF" }, { 36, "RARE" }, { 18, "NORMAL" } } },
    { "p_dynPress", "POLITICAL", "DIPLOMACY", "choice", "How hard galaxy events press leaders",
      "A galaxy event is a tale nobody has confirmed. It may press the leaders it names to respond - this is the most it can."
      .. " NORMAL: enough to stir them, never enough to call a council on its own. FULL: as hard as the tale says. OFF: tales"
      .. " never press a council.", opts = { { 0, "OFF" }, { 20, "LIGHT" }, { 40, "NORMAL" }, { 100, "FULL" } } },
    -- Claude / DEC-99 the DOSSIER CHRONICLE (Ken 2026-11-04: the recommendation is the default, the alternative an option)
    { "p_dosChron", "POLITICAL", "DIPLOMACY", "choice", "DOSSIER CHRONICLE shows",
      "What CHRONICLE on the DOSSIER board opens for a realm. THE LONG RECORD: everything kept between you, oldest first - what"
      .. " each of you did to the other and whether word reached them, their council's moves on you, the battles you both fought,"
      .. " the warships they bought from you. THEIR SIDE OF THE STORY: only what reached them, each thing you did marked by how it"
      .. " weighs with them now - held against you, answered, settled, faded - and what they have not heard listed apart.",
      opts = { { 1, "THE LONG RECORD" }, { 2, "THEIR SIDE OF THE STORY" } } },
    -- CLAUDE GB1 (DEC-100, Ken 2026-11-04 "I approve the governance board"; Government UI spec section 8, GOVERNMENT > THE BOARD)
    { "p_govRefresh", "POLITICAL", "GOVERNMENT", "choice", "Board refresh",
      "How often an open GOVERNMENT board looks for changes. It redraws only when something changed. WHEN OPENED: once each time"
      .. " you open it.", opts = { { 10, "ON CHANGE, CHECKED EVERY 10 S" }, { 30, "ON CHANGE, CHECKED EVERY 30 S" }, { 0, "WHEN OPENED" } } },
    { "p_govSectors", "POLITICAL", "GOVERNMENT", "choice", "Sectors on the board",
      "How the GOVERNMENT board lists your sectors and holdings. BY SYSTEM, FOLDED: a system where you hold two or more is one"
      .. " line until you open it. ONLY WHERE YOU ARE NEEDED: places under direct rule only. Fewer rows draw faster in a large realm.",
      opts = { { 1, "ALL" }, { 2, "BY SYSTEM, FOLDED" }, { 3, "ONLY WHERE YOU ARE NEEDED" } } },
    { codex = "GB2" }, -- CODEX GB2 (DEC-100 slice GB2, batch 436): Realms you can open, Other governments show; rows in aic_rows_codex.lua
    { codex = "TRAFFIC1" }, -- CLAUDE 925: TRAFFIC-CONTROL-1 'Stopping ships for your laws' (rows in aic_rows_codex.lua)
    -- CLAUDE GB3 (DEC-100 slice GB3, the Governor-only warrant agreed with Codex 2026-11-09)
    { "p_officeDuties", "POLITICAL", "GOVERNMENT", "bool", "Show office duties",
      "ON: an official's file on the GOVERNMENT board shows their duties in one line. OFF: hidden there; OFFICES OF STATE still lists them." },
    -- CLAUDE GB3 (Codex's warrant binding, aic_offices.lua GOV_WARRANT.quote)
    { "p_warrantQuote", "POLITICAL", "GOVERNMENT", "choice", "Officials quote their warrant",
      "How an office holder speaks from the warrant that defines their office. WHEN IT MATTERS: when you ask for something their"
      .. " office decides - a ship sent, money spent, a step only their superior may take - they answer from the clause that governs"
      .. " it. ALWAYS: every briefing carries their whole warrant. ONE LINE ONLY: only the line that says what their office does.",
      opts = { { 2, "WHEN IT MATTERS" }, { 1, "ALWAYS" }, { 0, "ONE LINE ONLY" } } },
    -- GEMINI SPEC-WORKFORCE-MIGRATION-1 (AGENT-WAYS anchor for aic_rows_codex.lua ["WFM1"])
    { codex = "WFM1" },
    -- CLAUDE SPEC-MIDDLEMAN (Ken 2026-11-05: "manipulation should work like this"; DEC-94 DECEIT-WAR's controls)
    { "p_claims", "POLITICAL", "DIPLOMACY", "choice", "Lies can move councils",
      "What you tell a realm's representative about another realm reaches its council as your word. It presses the council a"
      .. " little - never enough to call it on its own - and when it sits it decides whether to believe you: your standing with it,"
      .. " whether it is what they want to hear, what their own record says, and how often you were caught before. CLAIMS: a word"
      .. " they believe, that a realm means to attack them, can be the grounds for an ultimatum; war still needs the ultimatum first."
      .. " RUMOUR ONLY: they weigh your word but it is never grounds. OFF: your words about other realms are not passed on.",
      opts = { { 1, "CLAIMS" }, { 2, "RUMOUR ONLY" }, { 0, "OFF" } } },
    { "p_claimHold", "POLITICAL", "DIPLOMACY", "choice", "A story holds for",
      "How long a council goes on weighing what you told its people about another realm. After that your word is old news.",
      opts = { { 12, "12 H" }, { 24, "1 DAY" }, { 48, "2 DAYS" } } },
    { "p_claimExpose", "POLITICAL", "DIPLOMACY", "choice", "Stories are found out",
      "Whether a realm can learn that what you told it was false. BY THEIR DEEDS: when the realm you spoke of openly does the"
      .. " opposite of your story, the realm you told may work it out - likelier if it acted on your word. Found out, its"
      .. " representative tells you, trusts you less, and its council believes you less from then on. A true story is never"
      .. " found out. NEVER: no story is found out; one that never comes true is only doubted, quietly.",
      opts = { { 1, "BY THEIR DEEDS" }, { 0, "NEVER" } } },
    { "p_politics", "POLITICAL", "VASSALS", "bool", "Galactic politics",
      "Vassals and suzerains: protection, tribute, loyalty, estates, court. OFF releases every vassal at once and frees their"
      .. " relations - press OFF twice. Back ON, it starts with none.", confirmOff = "AGAIN: RELEASE ALL" },
    { "p_revolt", "POLITICAL", "VASSALS", "step", "Estates revolt at tension",
      "When a vassal's people and captains stay this tense two ticks running, the realm rises and breaks its oath by force."
      .. " OFF: only its council can renounce it.", fmt = offOr(plain) },
    { "p_aiProtect", "POLITICAL", "VASSALS", "bool", "AI realms offer protection",
      "A strong realm may offer its protection to a weaker friend at war; that realm's council answers. OFF: only you offer it." },
    { "p_voices", "POLITICAL", "VASSALS", "step", "Voices at court",
      "How many of a realm's own people - managers, captains, its representative - its council hears on what they think of you.",
      fmt = offOr(plain) },
    { "p_voiceMoves", "POLITICAL", "VASSALS", "choice", "Voices are heard on",
      "EVERY MOVE ABOUT YOU: whenever a council sits on anything about you - an alliance, a demand, a war, peace, protection - your"
      .. " people at that court are heard. PROTECTION AND PEACE ONLY: as before. Voices are facts the council weighs, never votes;"
      .. " they cost no extra thinking.",
      opts = { { "all", "EVERY MOVE ABOUT YOU" }, { "protect", "PROTECTION AND PEACE ONLY" } } },
    { codex = "DEC80" }, -- CODEX DEC80: agreed native office settings anchor; no layout change.
    { "p_agents", "POLITICAL", "ESPIONAGE", "step", "Agents per faction", "How many agents each AI faction may keep inside other factions at once.", fmt = plain },
    { "p_sight", "POLITICAL", "ESPIONAGE", "bool", "Bystanders see only the fleet",
      "Someone who sees a fleet in their own sector knows what they saw - how many ships, whose, where - not where it is going or"
      .. " why. OFF: being there tells them the whole plan." },
    -- PASSIVE-GALAXY (2), Ken 2026-11-08: a realm that chose to do nothing reconsiders sooner (live: 2 of 2 spy sittings NOTHING, 0 agents)
    { "p_restless", "POLITICAL", "ESPIONAGE", "choice", "How restless the galaxy is",
      "How soon a realm that chose to do nothing thinks again. Today it paces the heads of intelligence: one who chose no operation"
      .. " sits again after a day (CALM), half a day (ACTIVE) or six hours (VOLATILE). They still decide for themselves each time.",
      opts = { { 1, "CALM" }, { 2, "ACTIVE" }, { 3, "VOLATILE" } } },
    { "p_agentTerm", "POLITICAL", "ESPIONAGE", "choice", "Agent term",
      "How long an AI faction's agent stays in place when its spymaster names no term.",
      opts = { { 24, "24 HOURS" }, { 48, "48 HOURS" }, { 96, "96 HOURS" }, { 168, "168 HOURS" } } },
    { "p_heatBurn", "POLITICAL", "ESPIONAGE", "step", "Security after a burned spy",
      "How much a faction tightens its counter-intelligence when it catches a spy (out of 60): the next one is caught sooner.", fmt = plain },
    { "p_falseIntel", "POLITICAL", "ESPIONAGE", "bool", "Squeezed sources may lie",
      "Someone pressed or bribed for a secret may hand you a false one - the dice and their temper decide. OFF: what they give up is true." },
    -- CLAUDE W1 WHISPER CAMPAIGN (Ken 2026-11-06, ledger WHISPER-CAMPAIGN)
    { "p_whisper", "POLITICAL", "ESPIONAGE", "bool", "Whisper campaigns",
      "Order one of your officers to spread a story about a realm among another realm's people. He decides whether to do it. The"
      .. " story travels, the news calls it talk, every listener decides whether to believe it, and the council of the realm that"
      .. " hears it feels it - never enough to sit on its own. The realm it is about hears that it is being said. OFF: no story spreads." },
    { "p_peopleVoice", "POLITICAL", "ESPIONAGE", "choice", "How much the people sway a council",
      "What a realm's people come to believe from the talk going around turns their opinion of another realm; it fades in a day"
      .. " without new talk. Held strongly for six hours, it presses their council - most in elected and free realms (the Argon,"
      .. " Antigone, Hatikvah, Segaris), less under companies, faiths and clans, least under autocrats, castes and pirates; never"
      .. " the Xenon or the Kha'ak. EQUALLY: every realm's people count the same. NOT AT ALL: opinion never reaches a council.",
      opts = { { 1, "BY THE REALM'S NATURE" }, { 2, "EQUALLY" }, { 0, "NOT AT ALL" } } },
    { "p_rumTrace", "POLITICAL", "ESPIONAGE", "bool", "Rumours can be traced",
      "The realm a story is about asks around, once: a careless officer is easier to trace than a careful one. Traced, its"
      .. " representative tells you who spread it, trusts you less, and its council believes your word less from then on."
      .. " OFF: nobody ever finds out who started a story." },
    { "p_rumRel", "POLITICAL", "ESPIONAGE", "choice", "How far a rumour moves relations",
      "A realm that believes a story about another cools toward it - more for graver stories, once for each story. UP TO HOSTILE:"
      .. " talk alone never starts the shooting; an ultimatum or a war stays their council's decision. UP TO WAR: enough talk can"
      .. " tip two realms into fighting. NEVER: stories still turn people and councils, never relations.",
      opts = { { 1, "UP TO HOSTILE" }, { 2, "UP TO WAR" }, { 0, "NEVER" } } },
    { "s_gifts", "SOCIAL", "WORLD", "bool", "Gifts to other realms' people",
      "Talking to another realm's people, you can give them credits for whatever they need - food, water, medicine, repairs. It"
      .. " moves only when you confirm it, lands in that realm's treasury, and its people remember who helped them. OFF: an offer of"
      .. " money is only words." },
    { "s_giftAsk", "SOCIAL", "WORLD", "choice", "A gift followed by an ask",
      "Give a realm's people something, then ask them for a favour, their secrets or to look away, and they see what the gift was for."
      .. " READ AS A BRIBE: it is weighed as one - taken, the gift stays; refused, they hand it back and remember you tried to buy them."
      .. " ALWAYS A GIFT: each line is weighed on its own. A thank-you or a kind word after a gift changes nothing.",
      opts = { { 1, "READ AS A BRIBE" }, { 0, "ALWAYS A GIFT" } } },
    { "s_intentReader", "SOCIAL", "CONVERSATION", "choice", "Who reads what you attempt",
      "Whether your line is an attempt - a bribe, a threat, persuasion, a lie, a gift - and which one decides the dice. THE LISTENER: the person"
      .. " you speak to reads what you mean, however you put it (a moment's thought before they answer). THE WORDS: fixed phrases in your line"
      .. " decide, as before. With SETTINGS > JEV on, Jev reads your line in the listener's place. A pressed attempt button always decides.",
      opts = { { 1, "THE LISTENER" }, { 0, "THE WORDS" } } },
    -- CLAUDE SPEC-JEV-1 (Ken 2026-12-05): SETTINGS > JEV, a tab of its own beside the whole conversation setup
    -- CLAUDE JEV-P2-DEFAULT (Ken 2026-12-19, #217): Player2 serves Jev itself, so it is on by default there
    { "j_p2", "JEV", "JEV", "bool", "Jev with Player2",
      "ON: while the Player2 app voices your characters, Jev runs through it as well, with no key to enter - it counts as Use Jev on for"
      .. " every setting below. Player2 bills it in Joules: about 0.1 J for every 1,000 tokens Jev reads, a few hundredths of a Joule a"
      .. " line. OFF: Jev runs only when Use Jev is on." },
    { "j_on", "JEV", "JEV", "bool", "Use Jev",
      "ON: Jev, a small decision model, reads what you attempt with each line in about a quarter of a second, beside whichever service"
      .. " voices your characters (Player2, your own server or OpenRouter). Away from Player2 it needs an OpenRouter key - its own (below)"
      .. " or the one on the CONNECTION page - and costs about $0.00003 a line. Whenever Jev cannot answer, your conversation model reads"
      .. " the line. OFF: Jev runs only through the Player2 app, when Jev with Player2 is on; otherwise your conversation model reads"
      .. " every line, as before." },
    { "j_intent", "JEV", "JEV", "bool", "Jev reads what you attempt",
      "ON: with Use Jev on, Jev decides whether your line is a threat, a bribe, a plea, a deal, a claim, a gift, an offer to change sides"
      .. " or plain talk - the reading that decides the dice - instead of your conversation model, so the answer starts one to three"
      .. " seconds sooner. A pressed attempt button always decides. OFF: Jev does not read your lines." },
    { "j_promise", "JEV", "JEV", "bool", "Jev checks your officers' promises",
      "ON: with Use Jev on, when one of your officers answers that he is on his way, docking, attacking or trading but no order went"
      .. " out, Jev notices: the record under his reply says it was not done, and he remembers he was corrected. OFF: only the"
      .. " built-in word checks catch such promises." },
    { "s_intentClarify", "SOCIAL", "CONVERSATION", "choice", "When they can't tell what you mean",
      "THEY ASK: a line that could be read two ways - a veiled threat or a friendly warning - and they ask you plainly what you mean;"
      .. " a threat, an offer or an appeal that never says what you want, and they ask what you want. Dodge again and they take it the"
      .. " worse way. THEY GUESS: they take the likelier reading at once.",
      opts = { { 1, "THEY ASK" }, { 0, "THEY GUESS" } } },
    -- CLAUDE (Codex paused) 619 CLAIM-DICE-1 (Ken 2026-11-12 approved; live 2026-11-13)
    { "s_ownClaims", "SOCIAL", "CONVERSATION", "choice", "What you tell your own officers",
      "IS DIRECTION: telling one of your own officers how things stand - their duties, who they answer to, what you expect - is"
      .. " taken as their Commander's word, with no roll. IS WEIGHED: they weigh it like anyone's claim, on the dice. The DECEIVE"
      .. " button always rolls, and other realms' people always weigh what you tell them.",
      opts = { { 1, "IS DIRECTION" }, { 0, "IS WEIGHED" } } },
    -- CLAUDE AUTOBIO-1 (Ken 2026-11-21): a life story written at the first conversation, never pre-emptively
    { "s_autobio", "SOCIAL", "CONVERSATION", "choice", "Characters' life stories",
      "WRITTEN WHEN YOU FIRST TALK: the first time you open a channel to anyone - your officers, a foreign captain, a station"
      .. " manager - they set down their own life: where they grew up, what shaped them, what they value and want, how they talk,"
      .. " what they keep private. It is written once, kept for the campaign, and colours every answer; their first reply waits"
      .. " a moment while it is written. NOT WRITTEN: nobody new is written up, and stories already written are kept.",
      opts = { { 1, "WRITTEN WHEN YOU FIRST TALK" }, { 0, "NOT WRITTEN" } } },
    { "s_claimMerit", "SOCIAL", "CONVERSATION", "choice", "What the record backs is believed",   -- 491 CLAIM MERIT
      "YES: when you tell someone news that is on the public record - a war declared, a peace offered, an ultimatum - naming both realms,"
      .. " they believe you far more readily; a story the record does not back is weighed as before. NO: every claim is weighed alike.",
      opts = { { 1, "YES" }, { 0, "NO" } } },
    { "s_attemptBtns", "SOCIAL", "CONVERSATION", "choice", "Attempt buttons beside the input",
      "Buttons beside the message box - PERSUADE, BRIBE, THREATEN, DECEIVE, GIVE, POACH - say outright what your next line is, and the"
      .. " dice roll exactly that. SHOWN: press one, or just talk and your words are read. HIDDEN: your words alone. ONLY THE BUTTONS:"
      .. " words alone never roll - only a pressed button makes a line an attempt.",
      opts = { { 1, "SHOWN" }, { 0, "HIDDEN" }, { 2, "ONLY THE BUTTONS" } } },
    { "s_price", "SOCIAL", "WORLD", "bool", "Everyone has a price",
      "A bribe is weighed against what it would take to buy that person: a dock hand's price is small, a realm's representative's"
      .. " is large; greed lowers it, devotion to duty raises it, and a realm losing its war or short of supplies makes its people"
      .. " cheaper. Offer enough and most will take it - but never all: some refuse any sum. OFF: the sum offered does not matter." },
    { "s_sway", "SOCIAL", "WORLD", "choice", "How far money sways",
      "How much a large enough offer moves a bribe. NORMAL: offered their price, most are tempted. STRONG: money talks loudly."
      .. " WEAK: money helps, but character decides.",
      opts = { { 1, "NORMAL" }, { 2, "STRONG" }, { 3, "WEAK" } } },
    { "s_giftCap", "SOCIAL", "WORLD", "choice", "Largest gift",
      "The most one gift can carry. A larger sum is refused before anything is put on the table.",
      opts = { { 10000000, "10 MILLION" }, { 25000000, "25 MILLION" }, { 50000000, "50 MILLION" }, { 100000000, "100 MILLION" } } },
    -- CLAUDE GIFT-FADE-1 (Ken 2026-11-14, DEC-196)
    { "s_giftLast", "SOCIAL", "WORLD", "choice", "A gift's goodwill",
      "A gift warms what a realm's people say of you, and most of that fades within a few days. PART OF IT LASTS: a quarter of each"
      .. " gift's goodwill stays for good, up to +5 with any one realm - an old kindness is remembered. FADES AWAY: all of it fades;"
      .. " only new gifts and deeds keep you in their favour. INFLUENCE > THE PEOPLE shows each gift's worth when given, what is left"
      .. " and when it is gone.",
      opts = { { 1, "PART OF IT LASTS" }, { 0, "FADES AWAY" } } },
    { "s_crown", "SOCIAL", "WORLD", "choice", "How rulers read a popular commander",
      "When a realm's people think better of you than of their own government - your gifts, your deeds, against their wars, losses"
      .. " and shortages - their council is told. BY THEIR NATURE: each ruler decides by its own character; a republic may court you,"
      .. " a throne may fear you. ALWAYS WELCOME: no ruler sees a threat in it. ALWAYS THREATENED: every ruler does.",
      opts = { { 1, "BY THEIR NATURE" }, { 2, "ALWAYS WELCOME" }, { 3, "ALWAYS THREATENED" } } },
    -- BEGIN GEMINI SPEC-EMERGENCE-1 E4 (AGENT-WAYS 1-line anchor for Codex aic_rows_codex.lua ["EMERGENCE1"] rows)
    { codex = "EMERGENCE1" },
    -- END GEMINI SPEC-EMERGENCE-1 E4
    { "p_demands", "POLITICAL", "DIPLOMACY", "bool", "Rulers make demands of you",
      "A realm with grounds - your gifts to its people, lies about it traced to your officers, its people thinking better of you than"
      .. " of their own government - may demand that you stop, or summon you to answer in person, whether or not you are under its"
      .. " protection. Whether you comply is recorded and its council decides what follows. OFF: no realm makes demands of you." },
    -- CLAUDE ACCORDS A1 pair (UI-CANVAS-18 / SPEC-908 10.2): POLITICAL > ACCORDS
    { "p_acOn", "POLITICAL", "ACCORDS", "bool", "Accords",
      "Realms may bind themselves to defend each other in an Accord, founded on a threat both can see. POWER > ACCORDS shows yours and"
      .. " every other known. OFF: no Accord is founded and the view is hidden; one already signed is not dissolved by the switch." },
    { "p_acAiFound", "POLITICAL", "ACCORDS", "bool", "Other realms found Accords",
      "Two realms that share a real threat may found an Accord between themselves at their councils' sittings. OFF: only you can be"
      .. " party to a new one." },
    { "p_acPlayerParty", "POLITICAL", "ACCORDS", "bool", "You can be party to an Accord",
      "You may propose an Accord through a realm's representative - they carry it to their council, which signs or refuses. OFF: no"
      .. " realm founds one with you." },
    { "p_acMaxMembers", "POLITICAL", "ACCORDS", "choice", "Largest Accord",
      "The most realms one Accord may hold. Today every Accord is founded by two; the charter keeps this limit for when others join.",
      opts = { { 8, "8 REALMS" }, { 4, "4 REALMS" }, { 6, "6 REALMS" }, { 12, "12 REALMS" } } },
    { "p_acThreatH", "POLITICAL", "ACCORDS", "choice", "How recent a shared threat must be",
      "An Accord is founded on something both realms suffered - a common enemy, an attacker of both, a loss to the Xenon or the Kha'ak."
      .. " Older than this, it no longer counts.",
      opts = { { 72, "3 DAYS" }, { 24, "1 DAY" }, { 48, "2 DAYS" }, { 168, "7 DAYS" } } },
    { "p_acNoticeH", "POLITICAL", "ACCORDS", "choice", "Notice a member must give",
      "A member leaves by giving formal notice; its seat stands on NOTICE this long, bound by the Accord until it runs out.",
      opts = { { 6, "6 H" }, { 2, "2 H" }, { 12, "12 H" }, { 24, "1 DAY" } } },
    { "p_acRejoinH", "POLITICAL", "ACCORDS", "choice", "Wait before rejoining",
      "After leaving, how long before the same realms may found an Accord together again.",
      opts = { { 12, "12 H" }, { 6, "6 H" }, { 24, "1 DAY" }, { 48, "2 DAYS" } } },
    { "p_acCeremony", "POLITICAL", "ACCORDS", "bool", "The signing is marked in person",
      "When an Accord with you is signed or ends, its representative opens a channel and says so. OFF: the news and the record only." },
    { "p_demandH", "POLITICAL", "DIPLOMACY", "choice", "Time to meet a demand",
      "How long a realm gives you to meet its demand before it counts what you did.",
      opts = { { 24, "1 DAY" }, { 12, "12 H" }, { 48, "2 DAYS" } } },
    -- CLAUDE build 1069 (#191 S2): escort charters
    { "p_escortCharter", "POLITICAL", "DIPLOMACY", "choice", "Escort charters",
      "ON: you can ask a friendly realm's captain or envoy, in conversation, to escort one of your ships with one of its warships;"
      .. " the price is held when the warship takes the order and the unused part comes back if you end it early. Realms may also"
      .. " hire each other's warships. YOURS ONLY: only your own charters - realms hire no escorts from each other. OFF: no"
      .. " charters; every running charter ends and its warship goes back to its own duties.",
      opts = { { 2, "ON" }, { 1, "YOURS ONLY" }, { 0, "OFF" } } },
    -- CLAUDE build 1071 (#192 S2): safe-passage agreements
    { "p_safePassage", "POLITICAL", "DIPLOMACY", "choice", "Safe-passage agreements",
      "REALMS AND CORSAIRS: in conversation you can buy a realm's customs clearance or blockade passage, or a pirate band's"
      .. " truce, for a set time - their police, blockade and raiders then leave your ships alone. REALMS ONLY: no pirate"
      .. " truces; any truce you hold ends. OFF: no agreements; every agreement you hold ends. A pass is bought outright:"
      .. " ending it early returns nothing.",
      opts = { { 2, "REALMS AND CORSAIRS" }, { 1, "REALMS ONLY" }, { 0, "OFF" } } },
    -- GEMINI #193 SPEC-SURVEY-BROKER-1: negotiable resource survey packets and derelict hull leads
    { codex = "SURVEY1" },
    { "p_rumRealms", "POLITICAL", "ESPIONAGE", "bool", "Realms start rumours",
      "A realm at war, or with an old rival, may have its agents put a story about among another realm's people - and about you,"
      .. " if it is at war with you or caught your officers spreading lies about it. What the story says is its council's choice,"
      .. " at most one a day. Traced, the victim learns who started it. OFF: only your officers spread stories." },
    -- Claude / INTEL-WHAT-YOU-SAW slice 1 (Ken 2026-11-05)
    -- CLAUDE TACREP (Ken 2026-11-05, research record 4054618ed15b81c39c3fe0863049dc7d)
    -- CLAUDE SETUP-1 (DEC-103; trigger SETUP-TRIGGER 2026-11-05)
    { "o_setupGuide", "OTHER", "INTERFACE", "choice", "Setup guide",
      "WINDOW: the first time you open the hub on a save, a short guide shows what makes the galaxy think well - the connection,"
      .. " how much it thinks, your house rules, the keys - with OPEN or LATER for each. It shows once a save; THE WORLD tab opens it"
      .. " again. FIRST OFFICER'S BRIEFING: your second-in-command asks you five things for the log instead - your story, the"
      .. " galaxy, the faction leaders, house rules, the keys - drafting each answer for you to confirm; with no officer seated, the"
      .. " window. NEVER: the hub opens straight to its tabs.",
      opts = { { 1, "WINDOW" }, { 3, "FIRST OFFICER'S BRIEFING" }, { 2, "NEVER" } } },   -- 302
    -- CLAUDE (Codex paused) 610 ONBOARD-1 (Ken 2026-11-12: players did not understand the mod or its service words)
    { "o_guide", "OTHER", "INTERFACE", "choice", "Getting started",
      "FIRST DAYS: nine things to do in your first days - hail a captain, give an order, ask for something that can be refused,"
      .. " read the news - each ticked off when you have really done it. Your second-in-command writes to you as each is done,"
      .. " with what to try next and why it matters. Beside them THE GUIDE, a page for each part of AiLive, and IN PLAIN WORDS,"
      .. " what every service word means. THE WORLD tab opens it; the hub opens on it once on each save. NOTICES ONLY: the same"
      .. " nine, with a short notice in place of the officer's message (no thinking spent). GUIDE ONLY: the pages and the words,"
      .. " nothing ticked and no notices. OFF: none of it.",
      opts = { { 1, "FIRST DAYS" }, { 3, "NOTICES ONLY" }, { 2, "GUIDE ONLY" }, { 0, "OFF" } } },   -- 642 slice 2
    -- CLAUDE VOICE-ALL V1 (Ken 2026-11-07: "must be an LLM call, or a configuration so people can save tokens")
    { "o_voice", "OTHER", "MESSAGES", "choice", "Messages in their own words",
      "EVERY MESSAGE: whoever sends you a message writes it in their own manner, from what really happened - a representative who"
      .. " caught you lying, a council answering your petition, an officer reporting. PEOPLE AND REPORTS: routine notices stay plain."
      .. " PLAIN: every message in plain words, no thinking spent on them (saves calls to Player2).",
      opts = { { 2, "EVERY MESSAGE" }, { 1, "PEOPLE AND REPORTS" }, { 0, "PLAIN" } } },
    { "o_voiceRecord", "OTHER", "MESSAGES", "bool", "What happened, under each message",
      "Under a message written in someone's own words, one plain line says what actually happened. OFF: their words alone." },
    -- CLAUDE V4 pairing (VOICE contract, Codex's producer aic_sa SaRoutineMode): routine events fold into the officer's SITREP
    { "o_voiceRoutine", "OTHER", "MESSAGES", "choice", "Routine events",
      "FOLDED INTO SITREPS: routine events - a task force formed or stood down, an appointment review that changed nothing - become"
      .. " a line in the responsible officer's next situation report instead of a message each. Contacts, losses and requests always"
      .. " come on their own. EACH ON ITS OWN: every routine event is its own message.",
      opts = { { 1, "FOLDED INTO SITREPS" }, { 0, "EACH ON ITS OWN" } } },
    { "o_reportLog", "OTHER", "COMMS", "choice", "AiLive reports go to",
      "AILIVE TABS: every report goes to AiLive's own tabs - the AILIVE button in your Logbook (government, military, news, economy,"
      .. " personnel; each tab can be cleared) and the hub's INBOX tab (what needs you, losses, contacts, reports, records; hail the"
      .. " officer who sent it) - never to X4's Messages, which cannot be cleared; an urgent one still flashes on screen."
      .. " LOGBOOK: reports that need nothing from you - order receipts, routine reports, honours, appointments - are written to your"
      .. " Logbook (with Show on Map when the officer's ship is known); what needs you - a loss, a governor's request, an urgent call -"
      .. " still comes as a message. MESSAGES: every report comes as a message, as before. The inbox keeps what it holds either way.",
      opts = { { 3, "AILIVE TABS" }, { 1, "LOGBOOK" }, { 2, "MESSAGES" } } },   -- CLAUDE INBOX-1, LOGTABS-1 (#211)
    { codex = "TRAFFIC3" }, -- CLAUDE 925: TRAFFIC-CONTROL-1 'Hear a stop as it happens' (rows in aic_rows_codex.lua)
    { "p_seenMode", "POLITICAL", "ESPIONAGE", "choice", "What you know includes",
      "EVERYTHING YOU SAW: hostile ships your officers have in sight, and what a realm's council answered you alone (your protection"
      .. " refused, your terms from the table accepted or refused), are filed under INTEL > WHAT YOU KNOW - who saw or said it, where"
      .. " and when - certain at first and fading by the hour; a realm that wants them can be offered them in conversation. ONLY"
      .. " WHAT YOU GATHERED: only what you bought, got out of someone or your agents found.",
      opts = { { 1, "EVERYTHING YOU SAW" }, { 2, "ONLY WHAT YOU GATHERED" } } },
    { "p_intelMarket", "POLITICAL", "ESPIONAGE", "bool", "Intel market",
      "Intelligence you sell is worth less the more powers already know it, and nothing to one that does. OFF: one price, whoever knows it." },
    { "p_bluffAuth", "POLITICAL", "ESPIONAGE", "bool", "Claimed authority is a bluff",
      "ON: telling a foreign officer that their own command authorized you, to get classified material, is a deception the dice decide -"
      .. " believed, they hand over a real secret; seen through, their realm remembers it. OFF: the claim is read like any other line." },
    { "p_bluffReports", "POLITICAL", "ESPIONAGE", "bool", "Known reports can be handed over",
      "ON: an officer who believes your claimed authority can give you a report they actually know. What they hand over keeps its"
      .. " source and uncertainty; a failed bluff leaves it with them. OFF: only direct faction secrets can be taken this way." },
    { "p_bluffBand", "POLITICAL", "ESPIONAGE", "choice", "Bluffing an officer",
      "How readily a claimed authority is believed, on top of the officer's seniority, sense of duty and your standing. EASIER: +10. HARDER: -10.",
      opts = { { 10, "EASIER" }, { 0, "STANDARD" }, { -10, "HARDER" } } },
    { "p_itemGate", "POLITICAL", "ESPIONAGE", "bool", "Classified items wait for the dice",
      "ON: a classified data chip or dossier is handed over only when a bluff, bribe or threat lands, and a contract only when one was"
      .. " really signed; letters and keepsakes as before. OFF: whatever the speaker offers is handed over at once." },
    { "p_bluffEmpty", "POLITICAL", "ESPIONAGE", "choice", "A believed bluff with nothing to hand over",
      "When your claimed authority is believed by someone who holds none of what you asked for. THEY SAY SO: they know they hold"
      .. " none of it and tell you, and a note under the reply says nothing changed hands. NOTE ONLY: they answer as they will, with the"
      .. " same note. OFF: as before - they may promise a transmission that never comes.",
      opts = { { 1, "THEY SAY SO" }, { 2, "NOTE ONLY" }, { 0, "OFF" } } },
    -- #898 GRIEVANCES (aic_harms.lua): what a realm remembers of what was done to it
    { "p_harmsOn", "POLITICAL", "GRIEVANCES", "bool", "Realms remember harms",
      "Each realm keeps a record of what others did to it: ships and stations lost, sectors taken, spies caught, warships sold to its"
      .. " enemies. Its leaders answer from that record. OFF: nothing new is recorded, so no new harm can lead to a warning or an"
      .. " ultimatum; harms already on the record still count until they age out. Turning it back on loses nothing." },
    { "p_harmsKeep", "POLITICAL", "GRIEVANCES", "choice", "Harms are remembered for",
      "How long a realm keeps a harm on its record. Older harms go to the archive, never away. Never shorter than the longest of the"
      .. " times below.", opts = { { 168, "168 HOURS" }, { 336, "336 HOURS" }, { 720, "720 HOURS" } } },
    { "p_harmsCount", "POLITICAL", "GRIEVANCES", "choice", "What counts as a harm",
      "SEEN: only what the realm's own crews and stations saw. TRACED: also a sector lost after a realm destroyed our station there."
      .. " REPORTED: also what agents and officers report, which can be wrong.",
      opts = { { 1, "SEEN" }, { 2, "SEEN AND TRACED" }, { 3, "ALSO REPORTED" } } },
    { "p_harmsShown", "POLITICAL", "GRIEVANCES", "step", "Harms a council reads",
      "The most harms a council reads at one sitting: against it first, then what it is accused of, then what was done to its allies."
      .. " A harm a council could answer is always shown.", fmt = num("HARM") },
    { "p_warReasonH", "POLITICAL", "GRIEVANCES", "choice", "A harm stays a reason for war for",
      "How long a serious harm (a station destroyed, a spy caught, a sector taken) remains a reason a realm can give for an ultimatum.",
      opts = { { 24, "24 HOURS" }, { 72, "72 HOURS" }, { 168, "168 HOURS" } } },
    { "p_harmsCall", "POLITICAL", "GRIEVANCES", "choice", "Fresh harms call councils",
      "A fresh harm brings the victim's leaders together, once per offender every 6 hours. What you do never calls a council unless"
      .. " \"Councils may sanction you\" is on.", opts = { { 0, "OFF" }, { 4, "GRAVE ONLY" }, { 3, "SERIOUS AND GRAVE" }, { 2, "ALL" } } },
    { "p_harmsYou", "POLITICAL", "GRIEVANCES", "bool", "Harms involving you are remembered",
      "What you do to a realm, and what is done to you, is kept on the record. No council holds it against you unless \"Councils may"
      .. " sanction you\" is on, and then only what you do after you turn it on." },
    { "p_chainH", "POLITICAL", "GRIEVANCES", "choice", "An ultimatum's cause can be answered with a warning after",
      "Once a realm has cited a harm in an ultimatum, it cannot also demand compensation for it until this long has passed.",
      opts = { { 24, "24 HOURS" }, { 72, "72 HOURS" }, { 168, "168 HOURS" } } },
    { "p_yardNews", "POLITICAL", "GRIEVANCES", "choice", "Who hears that a shipyard armed their enemy",
      "EVERYONE: a shipyard is an open market and word of its buyers spreads. STATIONS IN THAT SECTOR: only realms with a station"
      .. " beside the yard learn of it.", opts = { { 1, "EVERYONE" }, { 2, "STATIONS IN THAT SECTOR" } }, lever = "yard" },
    { "p_harmsCourier", "POLITICAL", "GRIEVANCES", "choice", "Word of a distant harm arrives after",
      "When comms range is ON or SATELLITE, a realm learns of a harm far from its own stations only after word has travelled. With"
      .. " comms range OFF, every realm knows at once.", opts = { { 1, "1 HOUR" }, { 2, "2 HOURS" }, { 4, "4 HOURS" }, { 8, "8 HOURS" } } },
    -- SOCIAL
    { "s_worldEvents", "SOCIAL", "MEMORY", "step", "World events people remember",
      "How many recent galaxy events the galaxy keeps in mind. Each person you talk to knows the few that reach them; faction councils,"
      .. " spymasters and factions asking for warships weigh them all. Lowering it forgets the oldest for good.", fmt = plain },
    { "s_memOnce", "SOCIAL", "MEMORY", "bool", "One memory, one line",
      "A thing a person remembers about you is told to them once, even when they keep it both as a plain fact and as one that"
      .. " matters to them. OFF: as before - such a memory can come up twice." },
    { "s_recallSharp", "SOCIAL", "MEMORY", "bool", "Sharp recall",
      "What a person remembers when you speak to them weighs what you mean and the names you use together, reaches their newest"
      .. " memories as well as their oldest, puts the latest word on a matter first and does not repeat what was just said."
      .. " OFF: recall as before." },
    { "s_currentSituation", "SOCIAL", "MEMORY", "bool", "Where things stand now",   -- CODEX MEMORY-PAGES-1 (Codex's key, Claude's row, 765)
      "Before a person answers you, they are reminded where things stand today - their post, their ship and sector, the order they"
      .. " are on, how they stand with you and anything still owed to them - so an old memory never outweighs the present."
      .. " OFF: as before - they piece the present together from what they remember." },
    { "s_truthLabels", "SOCIAL", "CONVERSATION", "bool", "People tell fact from rumour",
      "What someone sees for themselves - their ship, their hold, their orders - they treat as fact. The news is what is being said and"
      .. " can be wrong; gossip is hearsay. OFF: everything they have heard is fact to them." },
    { "s_truthReports", "SOCIAL", "CONVERSATION", "bool", "Rumours are told as rumours",
      "Stories nobody can confirm - the galaxy's wilder tales, a guard's own account of trouble, gossip from the vassal courts - reach"
      .. " people as talk nobody has confirmed, and leaders as reports, not as what happened. OFF: they are told like any other news." },
    { "s_truthWords", "SOCIAL", "CONVERSATION", "bool", "Diplomatic news in plain words",
      "People hear a realm's move the way a newsreader would say it - who sought peace with whom, who declared war. OFF: they"
      .. " hear the raw move, as before." },
    -- CLAUDE SETUP-1 (DEC-103): HOUSE RULES, the commander's own rules for the storyteller (THE WORLD tab)
    { "s_houseRules", "SOCIAL", "CONVERSATION", "bool", "House rules",
      "The rules you write under THE WORLD > HOUSE RULES (\"Teladi never miss a mention of profit\") shape how characters speak"
      .. " and report, slot by slot. They never change the dice, money, ships or orders. OFF: nobody hears them; they stay on the page." },
    -- CLAUDE SETUP-1 slice 3 (THE WORLD > THE GALAXY)
    { "s_galaxy", "SOCIAL", "CONVERSATION", "choice", "The galaxy",
      "What every character knows of the world, read before every reply (THE WORLD > THE GALAXY). WRITTEN DEFAULT: the lines that"
      .. " ship with AiLive. YOURS: your own lines - changing one on the page makes it yours. OFF: characters know only the live"
      .. " game state and their own memories.", opts = { { 1, "WRITTEN DEFAULT" }, { 2, "YOURS" }, { 3, "OFF" } } },
    -- CLAUDE SETUP-1 slice 6 (THE WORLD > FACTION LEADERS)
    { "p_leaders", "POLITICAL", "COUNCILS", "choice", "Faction leaders",
      "Each realm's head - a name, a character and a voice (THE WORLD > FACTION LEADERS) - chairs its council and is named by its people."
      .. " ON FIRST CONTACT: drawn up the first time you talk with someone of that realm, one call. ALL AT THE START: every head when the"
      .. " game loads. OFF: realms decide by temperament alone; no leader is drawn up.",
      opts = { { 1, "ON FIRST CONTACT" }, { 2, "ALL AT THE START" }, { 3, "OFF" } } },
    -- CLAUDE SETUP-1 slice 5 (THE WORLD > SECRETS)
    { "p_secrets", "POLITICAL", "ESPIONAGE", "choice", "Who may know a secret",
      "Your classified lore under THE WORLD > SECRETS. BY CLEARANCE: a character of the secret's realm whose clearance reaches its"
      .. " marking knows it, and tells it only as their character would. NOBODY: the secrets stay on the page and are never told.",
      opts = { { 1, "BY CLEARANCE" }, { 2, "NOBODY" } } },
    -- CLAUDE DEC-118 SECRETS-LEAK half 1
    { "p_secretsTrade", "POLITICAL", "ESPIONAGE", "choice", "Secrets can change hands",
      "ON: when your persuasion, bribe, threat or deception lands with someone who knows one of their realm's secrets, they may tell it"
      .. " to you - it is kept on INTEL > WHAT YOU KNOW with who told you, and it weighs with that realm when you ask their representative"
      .. " to carry a petition (SECRET +10, TOP SECRET +15). It runs both ways: one of your own officers, turned by a foreign agent,"
      .. " may pass a secret of YOUR FLEET to that realm, whose council then weighs it. OFF: secrets shape what people say, and nothing"
      .. " more; what was already learned is kept.",
      opts = { { 1, "ON" }, { 0, "OFF" } } },
    -- CLAUDE SETUP-1 slice 4 (THE WORLD > YOUR COMMANDER)
    { "s_cmdrStory", "SOCIAL", "CONVERSATION", "choice", "Your story spreads",
      "Your own story under THE WORLD > YOUR COMMANDER. AS WORD TRAVELS: a realm friendly with you, or where someone is on good"
      .. " terms with you, knows all of it; a realm that only knows you hears your first line; one you have not met, nothing."
      .. " EVERYONE KNOWS IT: every character knows all of it. OFF: nobody hears it; it stays on the page.",
      opts = { { 1, "AS WORD TRAVELS" }, { 2, "EVERYONE KNOWS IT" }, { 3, "OFF" } } },
    -- CLAUDE SETUP-1 slice 2 (THE WORLD > PUBLIC FACTS, TRADITIONS)
    { "s_worldLore", "SOCIAL", "CONVERSATION", "bool", "Public facts and traditions",
      "Your lore under THE WORLD - facts everyone knows and each people's traditions - reaches the characters it touches when"
      .. " they talk to you, a few lines at a time. It never changes the dice, money, ships or orders. OFF: the lists stay, nobody"
      .. " reads them." },
    -- CLAUDE RELATIONSHIPS-1 (DEC-106)
    { "s_officerTies", "SOCIAL", "CONVERSATION", "bool", "Officer ties",
      "Your officers know who they served with, fought beside and clashed with - from the service record, as CORPS > BONDS shows it -"
      .. " and may speak of it when you talk. OFF: they speak as if they had no history with one another. Mentors are always known." },
    { "s_romance", "SOCIAL", "CONVERSATION", "choice", "Romance",   -- CLAUDE SPEC-ROMANCE-1 #274
      "You can court one of your own people in conversation: ask to court them, to be together, to marry, and hold the wedding."
      .. " They answer for themselves, from what they have come to feel for you, and they may say yes, not yet or no. ASK ONLY: that is the only way. ASK OR CHOOSE: you"
      .. " can also pick Beloved or Spouse on their file in WORLD > YOUR PEOPLE. OFF: no romance. It never changes orders, pay"
      .. " or the dice.",
      opts = { { "talk", "ASK ONLY" }, { "both", "ASK OR CHOOSE" }, { "off", "OFF" } } },
    { "s_romancePref", "SOCIAL", "CONVERSATION", "bool", "People have their own preferences",   -- CLAUDE SPEC-ROMANCE-1 #274
      "Each person is drawn either to the other sex or to their own - most to the other. It is never shown anywhere: you find"
      .. " out by talking with them, and someone who is not drawn to you says so and declines. OFF: it plays no part in"
      .. " who may say yes." },
    { "s_romanceWord", "SOCIAL", "CONVERSATION", "bool", "Word gets around",   -- CLAUDE SPEC-ROMANCE-1 #275
      "If you are married or betrothed and seeing someone else, the crew may talk. Each service day there is a chance that your"
      .. " partner hears of it, and they bring it up the next time you talk. OFF: they only know what you tell them." },
    { "s_romanceLeave", "SOCIAL", "CONVERSATION", "bool", "Partners can leave you",   -- CLAUDE SPEC-ROMANCE-1 #275
      "Someone you keep hurting tells you once that they are close to leaving; if it goes on, they end it and say why. Time alone"
      .. " never causes it, and care mends it. You can always end it yourself, by telling them. OFF: they stay, whatever you do." },
    { "s_romancePace", "SOCIAL", "CONVERSATION", "choice", "Courtship pace",   -- CLAUDE SPEC-ROMANCE-1 #274
      "What someone feels for you grows from the talks that truly move them and from how well you have come to know each"
      .. " other; it never fades with time. To go further than courting you must know them, have their trust, find out what makes"
      .. " them feel loved, and give it time: only days on which you talk count. SLOW: feelings grow half as fast and it takes twice"
      .. " the days. FAST: twice as fast in half the days, and a bond counts for twice as much.",
      opts = { { "slow", "SLOW" }, { "normal", "NORMAL" }, { "fast", "FAST" } } },
    { "s_private", "SOCIAL", "CONVERSATION", "choice", "Private conversations",   -- CLAUDE SPEC-PRIVATE-1 #274
      "For adults. Adds a PRIVATE button to the channel with someone you are courting, with or married to: a separate conversation"
      .. " on your OWN model, which stays between the two of you. OFF: no button. OPENROUTER: your own OpenRouter key, sent only to"
      .. " Venice and paid from your OpenRouter credit. OWN SERVER: the server at your address on the CONNECTION page. You are told"
      .. " where the words go, what it costs and what is kept before anything is sent. Not offered for anyone whose story gives an"
      .. " age under 18.",
      opts = { { "off", "OFF" }, { "openrouter", "OPENROUTER" }, { "own", "OWN SERVER" } } },
    { "s_privateModel", "SOCIAL", "CONVERSATION", "choice", "Private conversations: model",   -- CLAUDE SPEC-PRIVATE-1 #274 (1211)
      "Which model answers in a private conversation when it goes through OPENROUTER. All of them run at Venice, on your own key, and"
      .. " each has its own way of writing: DEEPSEEK remembers the small things, MINIMAX writes longer and more intensely, QWEN is the cheapest and can be"
      .. " busy, VENICE is short and simple. What was said before is kept"
      .. " when you change it. OWN SERVER uses the model you run there.",
      opts = { { "deepseek", "DEEPSEEK" }, { "minimax", "MINIMAX" }, { "qwen", "QWEN" }, { "venice", "VENICE" } } },
    { "s_privateAfter", "SOCIAL", "CONVERSATION", "choice", "After a private evening",   -- CLAUDE SPEC-PRIVATE-1 #274 (1211)
      "ONE MEMORY: afterwards they remember the evening in ordinary life the way a film shows it, by cutting away at the door - that you"
      .. " were together and what it meant to them, never the details - and what they feel for you moves with it. NOTHING: what happens"
      .. " there leaves no trace outside.",
      opts = { { "memory", "ONE MEMORY" }, { "nothing", "NOTHING" } } },
    { "s_crewTies", "SOCIAL", "CONVERSATION", "bool", "Crew get on - or don't",   -- CLAUDE SPEC-SHIPMATES-2 #273
      "People who serve on the same ship know each other as people: who is a friend, who they work well with, who rubs them the"
      .. " wrong way, and who you hold close. It colours how they speak of each other and never changes orders, skills or pay."
      .. " OFF: they know each other's names and posts only." },
    { "s_truthImpress", "SOCIAL", "CONVERSATION", "bool", "People know a hunch from a fact",
      "What someone remembers about you says where it came from - what they saw, what you told them, and their own hunches."
      .. " They may still trust a hunch; they know it is one. OFF: everything they remember about you is a fact to them." },
    { "s_promptLayout", "SOCIAL", "CONVERSATION", "choice", "Prompt layout",   -- CODEX DEC-104 (Codex's key, Claude's row)
      "How what a person knows is set out for them before they answer you. CLASSIC: one running briefing, as before. SECTIONED: the"
      .. " same facts, word for word, under short headed sections - who they are, what they know, what is happening, what you asked."
      .. " Nothing is added or left out; it costs a little more thought per reply.",
      opts = { { "classic", "CLASSIC" }, { "sectioned", "SECTIONED" } } },
    { "s_replyLen", "SOCIAL", "CONVERSATION", "choice", "How much people say",
      "How long a reply is. BRIEF: a line or two. NORMAL: a few sentences. FULL: they take their time.",
      opts = { { 1, "BRIEF" }, { 2, "NORMAL" }, { 3, "FULL" } } },
    { "s_chanLook", "SOCIAL", "CONVERSATION", "choice", "Comm channel look",
      "How a conversation reads. NEW: what the game did - an order refused, a payment made, a report not yet confirmed - is a"
      .. " line of its own, marked with what happened, apart from what they say. CLASSIC: the channel as it was.",
      opts = { { 1, "NEW" }, { 2, "CLASSIC" } } },
    { "s_chanRecord", "SOCIAL", "CONVERSATION", "choice", "Game record lines",
      "How much of a long game line the channel shows. BRIEF: its first words and what happened - EXPAND shows it whole."
      .. " FULL: all of it, every time.",
      opts = { { 1, "BRIEF" }, { 2, "FULL" } } },
    { "s_chanFill", "SOCIAL", "CONVERSATION", "choice", "Suggested lines",
      "What a click on one of the suggested lines does. FILL THE BOX: it is put in your message box to change or send as it is."
      .. " SEND AT ONCE: it is said straight away. A payment or a yes/no on the table always acts at once.",
      opts = { { 1, "FILL THE BOX" }, { 2, "SEND AT ONCE" } } },
    { "s_chanNum", "SOCIAL", "CONVERSATION", "bool", "Type a number to say a suggestion",
      "ON: typing just 1, 2 or 3 says the suggested line with that number - quick to answer in a fight. A number is still said as"
      .. " it is when they asked you for one (\"how many fighters?\"), when they gave you their own numbered list, or when a payment"
      .. " or a yes/no is on the table. OFF: a number you type is always said as it is." },
    { "s_truthLens", "SOCIAL", "CONVERSATION", "bool", "People hear through who they are",
      "Each person takes what they hear in their own way: a trusting dockhand passes a scandal on as fact, a suspicious one doubts"
      .. " even the news, a loyal officer is slow to believe what shames their own people, a frightened one makes bad news worse."
      .. " OFF: everyone weighs what they hear the same way." },
    { "s_truthRoll", "SOCIAL", "CONVERSATION", "bool", "Belief is left to the dice",
      "Whether someone believes a piece of talk is rolled once, on odds set by who they are - trusting or suspicious, loyal or not,"
      .. " steady or easily frightened. The same person always takes the same story the same way. OFF: they are only told who"
      .. " they are and make up their own minds." },
    { "s_bluff", "SOCIAL", "CONVERSATION", "bool", "People may bluff",
      "Anyone may bluff or lie to you - a captain who swears there is a fleet behind them may have nothing. The game always knows"
      .. " the truth. OFF: they may still lie about what they know, never with made-up numbers or names." },
    { "s_bluffLean", "SOCIAL", "CONVERSATION", "choice", "How often people bluff",
      "Whether someone bluffs when you threaten them or press them is down to the dice - bold, greedy people more often. RARELY"
      .. " and OFTEN shift everyone.", opts = { { -15, "RARELY" }, { 0, "AS THEY ARE" }, { 15, "OFTEN" } } },
    { "s_bluffRead", "SOCIAL", "CONVERSATION", "bool", "Sense a bluff",
      "When someone bluffs you, you may sense it - your way with people against their nerve - and the Read line says so."
      .. " OFF: you are never told; you find out when you call it." },
    { "s_truthLean", "SOCIAL", "CONVERSATION", "choice", "How much people believe what they hear",
      "Shifts the whole galaxy. TRUSTING: people believe more of what they are told. DOUBTING: they believe less.",
      opts = { { -3, "TRUSTING" }, { 0, "AS THEY ARE" }, { 3, "DOUBTING" } } },
    { "s_ground", "SOCIAL", "CONVERSATION", "bool", "Their situation sways a conversation",
      "ON: when you press a station manager for a deal, what they face counts as well as who they are - how short the station"
      .. " is, whether their realm is at war or its treasury strained, and whether they have another seller to turn to. A buyer"
      .. " with nowhere else to go gives more; one with other sellers gives less, and may grant a smaller premium. OFF: only"
      .. " their character and your standing count, as before." },
    { "s_diceDiff", "SOCIAL", "CONVERSATION", "choice", "Dice difficulty",
      "Shifts the odds of every attempt to persuade, bribe, threaten, deceive or recruit by 10 points. EASY: +10. HARD: -10.",
      opts = { { -10, "EASY" }, { 0, "STANDARD" }, { 10, "HARD" } } },
    { codex = "DICE-POLICY" }, -- CODEX DEC105 native row anchor; no layout change.
    { "s_rapport", "SOCIAL", "CONVERSATION", "step", "Trust kind words can build",
      "How far words alone can raise someone's trust in you (out of 100); beyond it, only deeds do. Threats and lies always count.", fmt = offOr(plain) },
    { "s_bonds", "SOCIAL", "CONVERSATION", "choice", "Bonds grow",
      "How fast friendship grows and cools. BY CULTURE: each people at its own pace - Boron warm quickly, Teladi slowly. SLOW halves"
      .. " it; FAST adds half again.", opts = { { 0.5, "SLOW" }, { 1, "BY CULTURE" }, { 1.5, "FAST" } } },
    -- CLAUDE COMPANION-1 #263 SPEC-BOND-DEEDS-1
    { "s_bondDeeds", "SOCIAL", "CONVERSATION", "bool", "Shared deeds build bonds",
      "Fighting beside one of your people, or promoting them, brings you closer - a little each time, never all at once - and they"
      .. " remember it. Threats and insults push them away. OFF: only talking brings you closer, and deeds are not remembered as bonds." },
    { "s_bondCore", "SOCIAL", "CONVERSATION", "bool", "Shared memories always come along",
      "The people you know keep in mind what you went through together, how they feel about you, what was promised and what"
      .. " they know you like - in every conversation, not only when you bring it up. OFF: they recall only what touches what"
      .. " is being said, and small talk can find them remembering nothing of you." },
    { "s_memWords", "SOCIAL", "CONVERSATION", "bool", "Memories in their own words",
      "What people remember of the fleet's records - reports, calls for help, orders that could not be carried out - is"
      .. " retold the way they would tell it, in a sentence, when you next speak with them. Their reports are kept apart as"
      .. " their recent duty, so what they remember of you is not crowded out by paperwork. The record itself is kept word for"
      .. " word. OFF: their memories stay as the records were filed." },
    { "s_compSlots", "SOCIAL", "CONVERSATION", "choice", "Companion slots",
      "How many people you can name a companion - a wingman, your right hand, a friend, family or a rival - on their file in"
      .. " CORPS. A companion speaks to you as what you named them, with the nature and the note you gave them. How close you"
      .. " are is still earned. Lowering this never unnames anyone.",
      opts = { { 3, "3" }, { 6, "6" }, { 10, "10" } } },
    { "s_compStory", "SOCIAL", "CONVERSATION", "bool", "Write their story",
      "In WORLD > YOUR PEOPLE you can write a companion's past by finishing a few short openings, and have the blanks filled in for you."
      .. " They speak from it and their life story is written around it. A story is a past, never an order: it moves no"
      .. " credits, cargo or ships, and trust is still earned. OFF: nothing of it is used; what you wrote is kept." },
    { "s_reachOut", "SOCIAL", "CONVERSATION", "choice", "People reach out to you",
      "Close contacts you have neglected write to you, informants report in, creditors come for what they are owed. RARE: only your"
      .. " closest, half as often. OFF: nobody writes first.", opts = { { 0, "OFF" }, { 1, "RARE" }, { 2, "NORMAL" } } },
    -- CLAUDE (Codex paused) 594 BL-PORT-1 slice 1 (THE QUEUE row 1): people who are not your friends reach you too, each for a recorded reason
    { "s_reachWho", "SOCIAL", "CONVERSATION", "choice", "Who reaches out to you",
      "ANYONE WITH A REASON: people who are not your friends write to you too, each for something the game recorded. The first"
      .. " of these: the manager of a station in your sector with a large open order asks whether you would supply it - hail them"
      .. " and offer a supply contract, or ignore it. If a ship of yours then delivers that ware there, the manager thanks you and"
      .. " a later supply pitch at that station stands better. FRIENDS AND CREDITORS: only close contacts, informants and people you owe,"
      .. " as before. How often anyone writes is the row above.",
      opts = { { 1, "ANYONE WITH A REASON" }, { 0, "FRIENDS AND CREDITORS" } } },
    -- CLAUDE (Codex paused) 612 REACH-2 (Ken 2026-11-12; live 594-606: 21 stations in one sector asked for wares you never carried)
    { "s_reachAsk", "SOCIAL", "CONVERSATION", "choice", "Station managers ask you for supply",
      "WHEN YOU COULD SUPPLY IT: the manager of a station in your sector writes about a large open order only when you could"
      .. " answer it - one of your ships there carries that ware, one of your stations produces it, or your ships have delivered"
      .. " to that station before. ANY LARGE ORDER: any station with a large open order may write. NEVER: managers do not ask."
      .. " Their thanks for a real delivery come either way.",
      opts = { { 1, "WHEN YOU COULD SUPPLY IT" }, { 2, "ANY LARGE ORDER" }, { 0, "NEVER" } } },
    { "s_security", "SOCIAL", "CONVERSATION", "bool", "Station security responds",
      "Violence or a credible threat aboard a station reaches its security: your standing pays, and repeat offences escalate."
      .. " OFF: station security never responds to what you say." },
    { "s_messTalk", "SOCIAL", "CREW LIFE", "step", "Mess talk: who hears it",
      "An officer you slighted or praised tells their superior and their peers - this many hear it. OFF: it goes no further.",
      fmt = offOr(num("OFFICER")) },
    { "s_moments", "SOCIAL", "CREW LIFE", "choice", "Captains speak up",
      "Your captains call in what happens to them - stopped for inspection, contraband found, a lockbox, out of ammunition."
      .. " URGENT ONLY: only when they need orders. OFF: they remember it but say nothing.",
      opts = { { 0, "OFF" }, { 1, "URGENT ONLY" }, { 2, "ALL" } } },
    { "s_momentRepeat", "SOCIAL", "CREW LIFE", "step", "Same moment again after",
      "A ship does not call in the same kind of moment again sooner than this.",
      fmt = function(v) local m = math.floor((tonumber(v) or 0) / 60); return m .. ((m == 1) and " MINUTE" or " MINUTES") end },
    { "s_eulogies", "SOCIAL", "CREW LIFE", "bool", "Eulogies",
      "At the memorial an officer who knew the fallen - protege, mentor, shipmate - speaks for them. OFF: no new eulogies; those spoken stay." },
    { "s_outbreaks", "SOCIAL", "WORLD", "step", "Outbreaks at once", "The most stations an outbreak can hold at once before it stops spreading.", fmt = plain },
    { "s_newsPace", "SOCIAL", "WORLD", "choice", "News travels",
      "How fast word of an event spreads. Its own sector and the realms it is about hear at once; elsewhere it takes a quarter hour"
      .. " a jump at NORMAL, and news with no place reaches the galaxy in about an hour and a half. Officers and intelligence people hear"
      .. " sooner, and sooner still when the galaxy talks freely (Comms range OFF). INSTANT: everyone hears everything at once."
      .. " With Comms range ON, a realm's proclamation reaches you the same way.",
      opts = { { 0, "INSTANT" }, { 0.1, "FAST" }, { 0.25, "NORMAL" }, { 1, "SLOW" } } },
    { "s_story", "SOCIAL", "THE PRESS", "choice", "Storylines",
      "The galaxy's politics read as stories: when two realms' councils keep naming each other, their story opens on INFLUENCE >"
      .. " STORYLINES - its chapters from tension to war to peace or ruin, each beat in the councils' own words. OFF: the councils'"
      .. " record alone. FEATURED WORD: when a story that touches you takes a dramatic turn, that realm's representative leaves you word,"
      .. " in their council's own words. BOARD ONLY: the board, no word.",
      opts = { { 2, "FEATURED WORD" }, { 1, "BOARD ONLY" }, { 0, "OFF" } } },
    { "s_storyOpens", "SOCIAL", "THE PRESS", "choice", "A storyline opens",
      "ON A DRAMATIC MOVE: a declaration of war, an ultimatum, a surrender or a broken alliance opens a story at once; anything lesser"
      .. " opens one only when the two realms name each other again within a day. ON THE SECOND MOVE: every story waits for that second"
      .. " naming. ON ANY MOVE: any council move between two realms opens one.",
      opts = { { 1, "ON A DRAMATIC MOVE" }, { 2, "ON THE SECOND MOVE" }, { 3, "ON ANY MOVE" } } },
    { "s_storyEnds", "SOCIAL", "THE PRESS", "choice", "A storyline ends",
      "How long a story stays open after its peace or ruin, for the aftermath, before it is marked ENDED.",
      opts = { { 86400, "A DAY AFTER PEACE" }, { 259200, "THREE DAYS AFTER PEACE" } } },
    { "s_storyEvery", "SOCIAL", "THE PRESS", "choice", "A featured beat at most every",
      "However much happens, a realm's word about a storyline reaches you at most this often - the most dramatic one that touches you.",
      opts = { { 1800, "30 MIN" }, { 3600, "60 MIN" }, { 7200, "120 MIN" } } },
    -- CLAUDE 802 NEWS-EVERY (Ken 2026-11-22: "the news is triggering way too fast ... should be like every half hour")
    { "s_newsEvery", "SOCIAL", "THE PRESS", "choice", "Galaxy newscast every",
      "How often the Galactic News Network airs its bulletin of the galaxy's wars, deals and troubles (game time). Each bulletin"
      .. " gathers everything since the last one, so a longer wait means fuller bulletins, not missed news.",
      opts = { { 3, "15 MIN" }, { 6, "30 MIN" }, { 12, "60 MIN" } } },
    -- CLAUDE (Codex paused) 540 DEAD-WORLD (F)
    { "s_newsVaried", "SOCIAL", "THE PRESS", "choice", "Headlines",
      "VARIED: the news anchor is shown its own recent headlines and leads each new one with the cycle's most important named event,"
      .. " so no two editions open alike. AS BEFORE: each headline is written with no memory of the last.",
      opts = { { 1, "VARIED" }, { 0, "AS BEFORE" } } },
    { "s_storyLevers", "SOCIAL", "THE PRESS", "choice", "Your move on a storyline",
      "OFFERED: a storyline shows the steps you can ask either side's council to take now - urge peace in a war, urge an alliance"
      .. " between friends, or take a side - each through that realm's representative, who may or may not carry it to them; their"
      .. " council weighs it at its next sitting. HIDDEN: the story and HAIL only.",
      opts = { { 1, "OFFERED" }, { 0, "HIDDEN" } } },
    -- CLAUDE (Codex paused) 546 STORY-1 S4c (ledger DEC-165, Ken 2026-11-10)
    { "s_storyWarn", "SOCIAL", "THE PRESS", "choice", "Warn your captains",
      "When a storyline is at war and ships of yours sit in either side's space, YOUR MOVE can warn their captains. ORDER THEM OUT:"
      .. " each answers you, and every ship not under an order you gave yourself is sent to the sector outside their space where most"
      .. " of your fleet stands. WARN ONLY: they answer; no ship is ordered. HIDDEN: no such move.",
      opts = { { 1, "ORDER THEM OUT" }, { 2, "WARN ONLY" }, { 0, "HIDDEN" } } },
    -- CLAUDE (Codex paused) 564 THE LOGBOOK SAYS WHY (Ken 2026-11-12: "scripted ... very bland ... there needs to be a why")
    { "s_bulletin", "SOCIAL", "THE PRESS", "choice", "War and peace in the logbook",
      "How the logbook tells you that two realms went to war, made peace or changed how they stand. WITH THE REASON: the ruler's own"
      .. " proclamation when there is one and its word has reached you; otherwise what the public record between the two holds, told"
      .. " by the news desk - and when nothing is on record, that neither side has given its reasons. PLAIN: one fixed line, as"
      .. " before. OFF: nothing is written there; NEWS and the proclamations still carry it.",
      opts = { { 2, "WITH THE REASON" }, { 1, "PLAIN" }, { 0, "OFF" } } },
    -- CLAUDE (Codex paused) 555 STORY-1 S4c-2 C (Ken 2026-11-10: decisions are made in conversation)
    { "s_storyAsks", "SOCIAL", "THE PRESS", "choice", "Captains ask for orders",
      "ON: when a storyline reaches an ultimatum or a war and ships of yours sit abroad in either side's space, the officer who"
      .. " answers to you for them asks what you want - stay, stand off, or come home - and you answer by talking to them. With"
      .. " 'Reports follow the corps chain' ON that is the top of their chain, for all of them; OFF, the senior officer on the spot."
      .. " Once per story per turn of events, one such message an hour at most. OFF: nobody asks.",
      opts = { { 1, "ON" }, { 0, "OFF" } } },
    -- CLAUDE (Codex paused) 552 STORY-1 S4c-2 (Ken 2026-11-10: from ultimatum, the alternatives as settings)
    { "s_storyWarnFrom", "SOCIAL", "THE PRESS", "choice", "Captains are warned from",
      "AN ULTIMATUM: the move is offered as soon as a storyline reaches an ultimatum - the last moment to pull a ship out before the"
      .. " shooting starts. WAR ONLY: it is offered once the war has begun.",
      opts = { { 1, "AN ULTIMATUM" }, { 2, "WAR ONLY" } } },
    { "s_storyWarnSay", "SOCIAL", "THE PRESS", "choice", "Warned captains answer",
      "ONE PER SECTOR: the senior captain in each sector answers for the ships with him. EACH SHIP: every captain answers for"
      .. " himself (one message per ship).",
      opts = { { 1, "ONE PER SECTOR" }, { 2, "EACH SHIP" } } },
    -- NEWSPOP S1 (aic_proclaim.lua; ledger UI-CANVAS-NEWSPOP, Ken 2026-11-08)
    { "s_procPops", "SOCIAL", "THE PRESS", "choice", "World news pops up",
      "When a realm makes a public move - a war, a peace, an alliance, an ultimatum, a denunciation - its ruler proclaims it to the galaxy"
      .. " in their own words, once the move is made. The newest shows among your notices while you fly (the ship still flies);"
      .. " NEWS > PROCLAMATIONS keeps them all, and the 'Read the latest proclamation' key (SETTINGS > KEYS) opens it. OFF: NEWS only.",
      opts = { { 3, "EVERY PUBLIC MOVE" }, { 2, "WARS, PEACE AND ALLIANCES" }, { 1, "ONLY WHAT TOUCHES YOU" }, { 0, "OFF" } } },
    { "s_procWords", "SOCIAL", "THE PRESS", "choice", "A proclamation is written",
      "IN THE RULER'S OWN WORDS: the realm's head writes it from the move on record, the council's statement and the story so far - one"
      .. " call per move. THE COUNCIL'S STATEMENT ONLY: the words the council spoke at its sitting, with no extra call.",
      opts = { { 1, "IN THE RULER'S OWN WORDS" }, { 0, "THE COUNCIL'S STATEMENT ONLY" } } },
    { "s_procOpens", "SOCIAL", "THE PRESS", "choice", "The full card opens",   -- 479 NEWSPOP S2
      "WHEN IT IS SAFE: when you are docked and no other screen is open, the newest proclamation opens on its own card. ONLY WHEN YOU"
      .. " ASK: it waits among your notices, and the 'Read the latest proclamation' key opens it.",
      opts = { { 1, "WHEN IT IS SAFE" }, { 0, "ONLY WHEN YOU ASK" } } },
    { "s_press", "SOCIAL", "THE PRESS", "bool", "The news as a newspaper",
      "NEWS opens on a front page: the lead story, the stories behind it, the front lines, outbreaks and shortages. OFF: NEWS is the plain"
      .. " list of every dispatch, newest first." },
    { "s_pressMast", "SOCIAL", "THE PRESS", "choice", "The paper's name",
      "The masthead over the front page.", opts = { { 1, "GNN" }, { 2, "THE GALACTIC DISPATCH" } } },
    { "s_pressTicker", "SOCIAL", "THE PRESS", "bool", "Breaking news line",
      "The weightiest stories of the last few hours, in one line across the front page." },
    { "s_pressQuiet", "SOCIAL", "THE PRESS", "step", "A story goes quiet after",
      "A story with no new report for this long is no longer DEVELOPING; the paper treats a fresh report as news of its own.",
      fmt = function(v) return tostring(math.floor(tonumber(v) or 0)) .. " HOURS" end },
    { "s_pressPlague", "SOCIAL", "THE PRESS", "bool", "One story per epidemic",
      "Every bulletin from one outbreak - where it spread, where it peaked, which stations were declared clear - is folded into one"
      .. " story. OFF: each bulletin is a story of its own." },
    { "s_pressThreads", "SOCIAL", "THE PRESS", "step", "Stories the paper follows",
      "The most stories kept in view at once; the quietest are dropped first. Fewer: a lighter page.", fmt = plain },
    -- PASSIVE-GALAXY (4), Ken 2026-11-08: NEWS > THE WEEK
    { "s_pressWeek", "SOCIAL", "THE PRESS", "choice", "The week covers",
      "How far back NEWS > THE WEEK looks: the councils that moved and those that held, the wars begun and ended, what waits on an"
      .. " answer, the feuds between captains and the battles, in game time.",
      opts = { { 1, "THE LAST DAY" }, { 3, "THE LAST 3 DAYS" }, { 7, "THE LAST 7 DAYS" } } },
    -- OTHER
    -- RU localization: the prompt that asks the neural network to answer in Russian (aic_langprompt.lua)
    { "o_langPrompt", "OTHER", "PROMPTS", "text", "Neural network language prompt",
      "This instruction is added to the system message of every request to the neural network and asks it to write its answers"
      .. " in Russian. JSON keys, ids, enum values and command words stay exactly as the prompt gives them. Clear the line and"
      .. " press Enter to turn it off. Type it and press Enter." },
    { "o_backend", "OTHER", "CONNECTION", "choice", "Conversation service",
      "Who gives your characters their words. PLAYER2: the Player2 app. YOUR OWN SERVER: a model server you run - llama.cpp, KoboldCpp,"
      .. " Ollama, LM Studio or any other that speaks the OpenAI chat format - at the address you type below, on this PC or your own"
      .. " network. If it is not running, nobody answers. OPENROUTER: models from openrouter.ai on your own account and credits;"
      .. " save your key below with SAVE KEY FROM CLIPBOARD and pick the model in the next rows."
      .. " Only PLAYER2 lets Long memory search by meaning; elsewhere it searches by words.", live = function(br) return br.LocalStatusText and br.LocalStatusText() or "" end,
      opts = { { "player2", "PLAYER2" }, { "custom", "YOUR OWN SERVER" }, { "openrouter", "OPENROUTER" } } },
    -- CLAUDE LAYERS-1 (Ken 2026-11-18): a model per layer of the game, with OPENROUTER (aic_layers.lua)
    { "o_layer_talk", "OTHER", "MODELS", "text", "TALK model",
      "Everyday conversation - station managers, traders, other factions' captains, police and civilians."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("talk") or "" end },
    { "o_effort_talk", "OTHER", "MODELS", "choice", "TALK thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_officers", "OTHER", "MODELS", "text", "OFFICERS model",
      "Your own officers when you talk with them, and the orders they take in those talks."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("officers") or "" end },
    { "o_effort_officers", "OTHER", "MODELS", "choice", "OFFICERS thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_leaders", "OTHER", "MODELS", "text", "LEADERS model",
      "Faction representatives and heads when you talk with them - diplomacy, leverage and lies with a motive."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("leaders") or "" end },
    { "o_effort_leaders", "OTHER", "MODELS", "choice", "LEADERS thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only."
      .. " Long-horizon decisions gain most from MEDIUM or HIGH.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_orders", "OTHER", "MODELS", "text", "ORDERS model",
      "The orders step: which ship does what, where - the execution layer."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("orders") or "" end },
    { "o_effort_orders", "OTHER", "MODELS", "choice", "ORDERS thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_combat", "OTHER", "MODELS", "text", "COMBAT model",
      "Decisions under fire - speed matters most here."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("combat") or "" end },
    { "o_effort_combat", "OTHER", "MODELS", "choice", "COMBAT thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only."
      .. " Under fire, LOW keeps decisions quick.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_command", "OTHER", "MODELS", "text", "COMMAND model",
      "Commanders' plan reviews, officers acting on their own, SITREPs and reports up the chain."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("command") or "" end },
    { "o_effort_command", "OTHER", "MODELS", "choice", "COMMAND thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_strategy", "OTHER", "MODELS", "text", "STRATEGY model",
      "Faction councils, their strategic heads and diplomacy between the factions - the decisions that shape wars."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("strategy") or "" end },
    { "o_effort_strategy", "OTHER", "MODELS", "choice", "STRATEGY thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only."
      .. " Long-horizon decisions gain most from MEDIUM or HIGH.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_government", "OTHER", "MODELS", "text", "GOVERNMENT model",
      "Sector governors, their upkeep and their military requests."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("government") or "" end },
    { "o_effort_government", "OTHER", "MODELS", "choice", "GOVERNMENT thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_economy", "OTHER", "MODELS", "text", "ECONOMY model",
      "Business, loans, supply deals and what a war needs."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("economy") or "" end },
    { "o_effort_economy", "OTHER", "MODELS", "choice", "ECONOMY thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_intelligence", "OTHER", "MODELS", "text", "INTELLIGENCE model",
      "Espionage - who spies on whom, and what they do with what they learn."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("intelligence") or "" end },
    { "o_effort_intelligence", "OTHER", "MODELS", "choice", "INTELLIGENCE thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_careers", "OTHER", "MODELS", "text", "CAREERS model",
      "Promotion boards, exams, schools, appointments and veterans."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("careers") or "" end },
    { "o_effort_careers", "OTHER", "MODELS", "choice", "CAREERS thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_story", "OTHER", "MODELS", "text", "STORY model",
      "The lore: news editions, rumours and voices, battle colour and the galaxy's dynamic events."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("story") or "" end },
    { "o_effort_story", "OTHER", "MODELS", "choice", "STORY thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    { "o_layer_upkeep", "OTHER", "MODELS", "text", "UPKEEP model",
      "Bookkeeping inside a conversation - reading what you meant, memory notes, receipts and phrasing. Short, precise calls."
      .. " With OPENROUTER, the model for this layer as openrouter.ai names it, or empty for the default (the OpenRouter model on"
      .. " CONNECTION). Pick one with REFRESH MODELS and PICK FOR, or type it and press Enter.",
      live = function(br) return br.LayerStatus and br.LayerStatus("upkeep") or "" end },
    { "o_effort_upkeep", "OTHER", "MODELS", "choice", "UPKEEP thinking",
      "How hard a model that reasons thinks on this layer before it answers. AUTO: short calls think briefly, longer ones as the"
      .. " model likes. HIGH thinks longest - slower, and the thinking is paid for; LOW answers fastest. A model that does not"
      .. " reason ignores it. With OPENROUTER only.",
      opts = { { "auto", "AUTO" }, { "low", "LOW" }, { "medium", "MEDIUM" }, { "high", "HIGH" } } },
    -- CLAUDE OPENROUTER-1 (Ken 2026-11-17): the OpenRouter model, typed as OpenRouter names it
    { "o_orModel", "OTHER", "CONNECTION", "text", "OpenRouter model",
      "With OPENROUTER: the model your characters use, as openrouter.ai names it - openai/gpt-oss-120b is the one AiLive is built"
      .. " around; openai/gpt-oss-20b costs far less; any model on openrouter.ai/models works. You pay OpenRouter for what is used."
      .. " Type it and press Enter.", live = function(br) return br.LocalStatusText and br.LocalStatusText() or "" end },
    -- CLAUDE LOCAL-ADDR-1 (Ken 2026-11-16): the address and model of YOUR OWN SERVER, typed in
    { "o_localAddress", "OTHER", "CONNECTION", "text", "Your server's address",
      "Where YOUR OWN SERVER answers, as host and port: 127.0.0.1:5001 for llama.cpp or KoboldCpp on this PC, 127.0.0.1:11434 for Ollama,"
      .. " 127.0.0.1:1234 for LM Studio, or another PC's address on your network. Plain http only. Type it and press Enter.",
      live = function(br) return br.LocalStatusText and br.LocalStatusText() or "" end },
    { "o_localModel", "OTHER", "CONNECTION", "text", "Model name on your server",
      "The model YOUR OWN SERVER should use, as the server names it (Ollama and LM Studio need one, e.g. qwen3.5:9b). Leave it empty"
      .. " and the server uses the model it has loaded. Type it and press Enter." },
    -- CLAUDE LOCAL-1 (Ken 2026-11-16): a server on this PC answers this many calls at once (aic_local.lua LlmCap)
    { "o_localSlots", "OTHER", "CONNECTION", "step", "Calls your own server takes at once",
      "With YOUR OWN SERVER: how many calls go to it at the same time. Your own words and a decision under fire go straight in,"
      .. " behind at most this many. A server started with one slot: 1. Has no effect on PLAYER2.", fmt = plain },
    -- CLAUDE LOCAL-WAIT-1 (live 2026-11-16: a 9B model beside X4 on one 12 GB card could not answer inside 90 seconds)
    { "o_localWait", "OTHER", "CONNECTION", "choice", "How long to wait for your own server",
      "With YOUR OWN SERVER: how long a question waits for its answer before the line drops. A model sharing your graphics card"
      .. " with X4 can be slow, most of all on a long conversation. Player2 always waits 90 seconds.",
      opts = { { 90, "90 SECONDS" }, { 180, "3 MINUTES" }, { 300, "5 MINUTES" }, { 600, "10 MINUTES" } } },
    -- CLAUDE LOCAL-FIT-1 (Ken 2026-11-16: "8k context window, in game testing")
    { "o_localFit", "OTHER", "CONNECTION", "choice", "How much each character is told",
      "With YOUR OWN SERVER: FIT MY SERVER tells each character what fits the room your server reported - first what your words"
      .. " do not touch is left out, then the long parts are shortened, then older lines of the talk. AS WRITTEN sends everything, which"
      .. " needs a server with 32K of room for your own officers. Player2 is always told everything.",
      opts = { { 1, "FIT MY SERVER" }, { 0, "AS WRITTEN" } } },
    -- CLAUDE PROMPT-8K S4 (Ken 2026-11-16: "as long as the execution is faithful to the orders")
    { "o_ordersStep", "OTHER", "CONNECTION", "choice", "How orders are written",
      "AUTO: on Player2, OpenRouter and your own server, a short separate step first works out what you ordered - it can only name"
      .. " real ships, places and wares - then the character answers, and may still refuse. On Player2 a step that takes longer than"
      .. " a few seconds is skipped for that line. IN THE SAME REPLY: the character writes the orders inside the answer, as before.",   -- CLAUDE SAYDO-ROOT-1 (Ken B1 BOTH)
      opts = { { 1, "AUTO" }, { 0, "IN THE SAME REPLY" } } },
    { "o_localFormat", "OTHER", "CONNECTION", "choice", "How your own server keeps to the reply format",
      "With YOUR OWN SERVER running llama.cpp or KoboldCpp: STRICT holds every answer to the shape the mod reads, from its first word -"
      .. " nothing before it, every required part present - so a small model cannot ramble off or answer into nothing. ASK only asks"
      .. " for it, as PLAYER2 is asked; use it if your server refuses STRICT. Other servers are always asked.", opts = { { 1, "STRICT" }, { 0, "ASK" } } },
    { "o_bgInflight", "OTHER", "CONNECTION", "step", "Background thinking at once",
      "How many decisions out of your sight - councils, reports, reviews - may be thought over at the same time. More: quicker, heavier.", fmt = plain },
    { "o_think", "OTHER", "THINKING", "choice", "How much the galaxy thinks",
      "How often councils, governors, officers and spymasters may think in a real hour of play. Your conversations and narrowly owed work are counted separately."
      .. " A row you set yourself keeps your choice. FOLLOW removes those choices only after a second press. On a local server FRUGAL lightens its work.",
      live=function(br) return br.BudgetSummary and br.BudgetSummary() or "" end,
      opts={{1,"FRUGAL"},{2,"STANDARD"},{3,"GENEROUS"},{4,"NO LIMIT"}} },
    { "o_thinkHour", "OTHER", "THINKING", "choice", "The galaxy's thinking an hour (not your talk)",
      "Tokens admitted for the galaxy in a real hour of play. Your conversations and narrowly owed work are separate. Admitted replies may finish above an estimate;"
      .. " their full reported cost remains charged before more world work. Colour, autonomous commanders and spies wait first. A disabled category stays held.",
      opts={{30000,"30 THOUSAND - 1.5 MILLION ALLOWANCE OVER 50 H"},{100000,"100 THOUSAND - 5 MILLION ALLOWANCE OVER 50 H"},{250000,"250 THOUSAND - 12.5 MILLION ALLOWANCE OVER 50 H"},{0,"NO SHARED LIMIT"}} },
    { "o_thinkAway", "OTHER", "THINKING", "choice", "When you are away",
      "After no recorded game activity for this many real minutes, lower world thinking. Foreground letter, number, function and numpad keys count; mouse or controller-only play may not."
      .. " QUIET keeps officers under fire, one council and one news edition per real hour; explicitly HELD rows stay held. Your orders and owed reports remain separate.",
      opts={{0,"AS WHEN PLAYING"},{1,"FRUGAL AFTER 20 MIN"},{2,"QUIET AFTER 20 MIN"},{3,"QUIET AFTER 10 MIN"}} },
    { "o_thinkWindow", "OTHER", "THINKING", "choice", "How the hourly allowance is enforced",
      "ROLLING: hold new world work when the preceding credited real hour plus reservations reaches the allowance. BURSTABLE: limit the refill average with a half-hour reserve."
      .. " Replies can cost more than estimated in either mode; that cost remains charged. Pauses and time outside the game earn no credit. Your talk remains separate.",
      opts={{1,"ROLLING REAL HOUR"},{2,"BURSTABLE AVERAGE"}} },
    { "o_thinkWire", "OTHER", "THINKING", "bool", "Unvoiced news when editions must wait",
      "When an edition must wait, public facts can still reach the logbook as wire copy, without an alert or a voiced broadcast. At most one batch per real hour."
      .. " OFF: unread items stay queued for a later voiced edition. The news category controls voiced editions and political developments." },
    { "o_tcFire", "OTHER", "THINKING", "choice", "Officers deciding under fire",
      "Shared across the galaxy per real hour of play. Officers keep their current orders. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {4,"4 AN HOUR"}, {8,"8 AN HOUR"}, {18,"18 AN HOUR"}, {36,"36 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcReports", "OTHER", "THINKING", "choice", "Officers' reports",
      "Shared across the galaxy per real hour of play. Reports owed to you always arrive; other reports wait. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {3,"3 AN HOUR"}, {6,"6 AN HOUR"}, {12,"12 AN HOUR"}, {24,"24 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcPlans", "OTHER", "THINKING", "choice", "Plan reviews across your whole fleet",
      live=function(br)
          local n=tonumber(br._planCount)
          if not n then return "Plans on watch: awaiting the engine's next count." end
          local r=br.LlmRate and br.LlmRate("plans") or 0
          if n<=0 then return "No eligible fleet plans were on watch at the engine's last count." end
          if r<=0 then return n.." plans on watch; ordinary reviews are held." end
          if r>=99 then return n.." plans on watch; ordinary reviews are as needed." end
          return n.." plans share "..r.." ordinary reviews per real hour: about "..string.format("%.1f",60*n/r).." minutes each if shared equally."
      end,
      "Shared across the galaxy per real hour of play. An unchanged plan keeps running; a changed situation waits for a fresh review. Reviews caused by your order are separate. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {2,"2 AN HOUR"}, {4,"4 AN HOUR"}, {12,"12 AN HOUR"}, {30,"30 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcCouncils", "OTHER", "THINKING", "choice", "Faction councils",
      "Shared across the galaxy per real hour of play. A council waits with its grievances still standing. Nothing is decided for it. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {1,"1 AN HOUR"}, {3,"3 AN HOUR"}, {5,"5 AN HOUR"}, {8,"8 AN HOUR"}, {12,"12 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcNews", "OTHER", "THINKING", "choice", "Galaxy news",
      "Shared across the galaxy per real hour of play. The news keeps its items for the next edition. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {2,"2 AN HOUR"}, {4,"4 AN HOUR"}, {6,"6 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcVoices", "OTHER", "THINKING", "choice", "Personal voices",
      "Shared across the galaxy per real hour of play. Letters, memorials and moments wait. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {3,"3 AN HOUR"}, {6,"6 AN HOUR"}, {12,"12 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcDiplomacy", "OTHER", "THINKING", "choice", "Talks between realms",
      "Shared across the galaxy per real hour of play. The talks wait; no offer or agreement is invented. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {2,"2 AN HOUR"}, {4,"4 AN HOUR"}, {8,"8 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcGovernors", "OTHER", "THINKING", "choice", "Governors and their requests",
      "Shared across the galaxy per real hour of play. The governor keeps existing assignments; new requests wait. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {2,"2 AN HOUR"}, {6,"6 AN HOUR"}, {12,"12 AN HOUR"}, {24,"24 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcEconomy", "OTHER", "THINKING", "choice", "Trade, loans and war supply",
      "Shared across the galaxy per real hour of play. Existing debts and contracts stand; new decisions wait. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {2,"2 AN HOUR"}, {6,"6 AN HOUR"}, {10,"10 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcCareers", "OTHER", "THINKING", "choice", "Careers, boards and honours",
      "Shared across the galaxy per real hour of play. No career, hearing or honour is decided in anyone's name. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {4,"4 AN HOUR"}, {6,"6 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcSpies", "OTHER", "THINKING", "choice", "Spymasters of other realms",
      "Shared across the galaxy per real hour of play. The spymaster skips this sitting; no operation is invented. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {4,"4 AN HOUR"}, {8,"8 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcMemory", "OTHER", "THINKING", "choice", "Memories filed for recall",
      "Shared across the galaxy per real hour of play. Filing waits; no memory is deleted to make room. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {3,"3 AN HOUR"}, {6,"6 AN HOUR"}, {12,"12 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcAutonomy", "OTHER", "THINKING", "choice", "AI commanders on their own",
      "Shared across the galaxy per real hour of play. The commander keeps existing orders and skips a decision. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {6,"6 AN HOUR"}, {12,"12 AN HOUR"}, {99,"AS NEEDED"} } },
    { "o_tcColour", "OTHER", "THINKING", "choice", "Ship names, corps voice and galaxy colour",
      "Shared across the galaxy per real hour of play. The existing name or voice remains; no decision is fabricated. AS NEEDED removes this category limit; the shared allowance still applies. Your conversations and narrowly owed work are separate.", opts={ {0,"HELD"}, {1,"1 AN HOUR"}, {4,"4 AN HOUR"}, {8,"8 AN HOUR"}, {99,"AS NEEDED"} } },
    -- CLAUDE (Codex paused) 565 ANSWER ROOM (live 563: a model that reasons first answered nothing; the Bannerlord mod sends no ceiling)
    { "o_room", "OTHER", "CONNECTION", "choice", "Room for the model's answer",
      "Every question to the model carries a ceiling on how much it may write back, and a model that thinks before it answers spends"
      .. " that ceiling on thinking first. GENEROUS: four times the written ceiling, so such a model still has room to answer - you"
      .. " pay only for what it actually writes. AS WRITTEN: the ceilings as they were; a thinking model may come back empty."
      .. " NO CAP: no ceiling is sent and the service's own limit applies.",
      opts = { { 4, "GENEROUS" }, { 1, "AS WRITTEN" }, { 0, "NO CAP" } } },
    { "o_retries", "OTHER", "CONNECTION", "step", "Retries when the service stumbles",
      "When the conversation service answers with a server fault, the same question is sent again this many times - after 2 seconds, then"
      .. " 6 - before it counts as no answer. Each retry is spent like a new question. 0: never sent again. (Player2's own brief refusals"
      .. " are always tried again, up to 6 times.)", fmt = plain },
    { "o_sitSelect", "OTHER", "CONNECTION", "choice", "Briefings chosen by the situation",
      "What a briefing carries when there is more than it needs. BY NAMES: the parts that select keep what the decision is about (the newscast keeps the war fronts this cycle's news names and says how many others it left out) - no extra calls. OFF: every briefing carries everything, as before.",
      opts = { { 0, "OFF" }, { 1, "BY NAMES" } } },
    { "o_telemetry", "OTHER", "CONNECTION", "choice", "Send error reports to the author",   -- CLAUDE SPEC-TELEMETRY-1 (#184)
      "Lets AiLive tell its author when one of its own systems fails on your PC, so it gets fixed without anyone writing a report."
      .. " Sent: the AiLive version and build, the game version and language, which AI service and model you use, how many of its"
      .. " answers failed, and the errors AiLive caught, with any folder names, user names and long numbers removed. Never sent:"
      .. " your conversations, your name, your saves or your service key. A random number groups one install's reports; turning this"
      .. " OFF forgets it. ERRORS + SESSION SUMMARY also sends which settings you changed, once a session. OFF (default): nothing is sent.",
      opts = { { 0, "OFF" }, { 1, "ERRORS" }, { 2, "ERRORS + SESSION SUMMARY" } } },
    { "o_promptTrace", "OTHER", "CONNECTION", "choice", "Briefing record in the log",
      "Each conversation writes one line to the debug log naming every part of the person's briefing and how long it is - to check"
      .. " what they were told. FULL: every part's opening words as well. OFF: nothing written. What they are told is the same either way.",
      opts = { { 0, "OFF" }, { 1, "SUMMARY" }, { 2, "FULL" } } },
    { "o_codec", "OTHER", "SAVES", "bool", "Fast memory files",
      "Memories are written by AiLive's own codec - quicker, the same text. OFF: the plain writer. Either reads every record." },
    { "o_journal", "OTHER", "SAVES", "step", "Backup journal kept for",
      "The backup journal keeps one copy an hour of every record for this long.", fmt = num("HOUR") },
    { "o_hud", "OTHER", "INTERFACE", "bool", "Your commanders in flight",
      "YOUR COMMANDERS: each commanding officer's ship, what that officer is doing, the ships under them, idle ones and hostiles nearby, in a strip across the top of the flight view; it steps aside while a menu is open." },
    { "o_fullChain", "OTHER", "DEBUG", "bool", "Full chain-of-command testbed",
      "ON: opens the E6 Fleet establishment without fleet-size or territory requirements and waives service qualifications for your explicit promotions, including Admiral."
      .. " You remain Commander-in-Chief. Officers, ships, credits and appointments are not created by this switch; ownership, occupied posts and disciplinary bars still apply."
      .. " OFF: normal establishment and promotion rules resume. Ranks already granted and occupied posts remain; excess posts are over establishment." },
    -- CLAUDE (Codex paused) 562 (Ken 2026-11-12: typing after a send went to the game as hotkeys)
    { "o_keepTyping", "OTHER", "INTERFACE", "choice", "The message box keeps the keyboard",
      "In a conversation, the message box takes the keyboard back by itself, so what you type next is your next line and never a"
      .. " cockpit key. AFTER YOU SEND AND AFTER A REPLY: both times, and words typed while you waited are kept. AFTER YOU SEND: once."
      .. " NO: you click the box each time.",
      opts = { { 2, "AFTER YOU SEND AND AFTER A REPLY" }, { 1, "AFTER YOU SEND" }, { 0, "NO" } } },
    -- CLAUDE (Codex paused) 556 ADDON-API-1 (Ken 2026-11-11)
    { "o_addon", "OTHER", "INTERFACE", "choice", "Add-on interface",
      "For add-ons that run beside AiLive, such as a speech add-on. WHEN AN ADD-ON ASKS: AiLive labels its requests and announces"
      .. " replies only while an add-on has asked for it; with none installed nothing changes. ALWAYS: the labels are sent on every"
      .. " request. OFF: never, and an add-on is told so.",
      opts = { { 1, "WHEN AN ADD-ON ASKS" }, { 2, "ALWAYS" }, { 0, "OFF" } } },
    { "o_health", "OTHER", "INTERFACE", "choice", "Systems check messages",
      "Fleet Engineering tells you when part of AiLive failed to start, or the link to the conversation service is down. OFF: silence - AiLive > DEBUG"
      .. " still shows it.", opts = { { 0, "OFF" }, { 1, "FAILURES ONLY" } } },
    -- Claude / UI-16 the hub frame's status bar
    { "o_hubBar", "OTHER", "INTERFACE", "choice", "Hub status bar",
      "The line above the AiLive tabs. FULL: your name, credits, the date and your sector, the galaxy's thinking this hour against your allowance,"
      .. " and whether the conversation service answers. AILIVE ONLY: the thinking and the service - X4 shows the rest. OFF: the title and CLOSE only.",
      opts = { { 1, "FULL" }, { 2, "AILIVE ONLY" }, { 3, "OFF" } } },
    -- CLAUDE SIMPLE-UI-1 (Ken 2026-11-25): the Simplified interface beside Classic - a view, nothing in the game changes
    { "o_uiMode", "OTHER", "INTERFACE", "choice", "Interface",
      "SIMPLIFIED: TODAY first - what needs you and what changed - then PEOPLE, REALMS and FLEET, in plain words, every detail one press"
      .. " away. CLASSIC: every board and every number, as before. Nothing in the game changes either way.",
      opts = { { 0, "CLASSIC" }, { 1, "SIMPLIFIED" } } },
    -- Claude / UI-16 slice 2 tab badges
    { "o_tabBadges", "OTHER", "INTERFACE", "bool", "Tab badges",
      "ON: a tab shows how many things wait there - CORPS the decisions in the Orders of the Day, FLEET the officers whose last orders"
      .. " failed, INFLUENCE the offers made to you that still stand. Hover a badge to read what it counts. OFF: plain tabs." },
    -- Claude / UI-18 the flight notices (D2)
    { "o_hudNotices", "OTHER", "INTERFACE", "choice", "Flight notices",
      "ON: what the game did, at the right of the flight view for five minutes - an order of yours or your officers' that ran to its end,"
      .. " was cancelled or refused, a ship of ours lost, decisions waiting on you; newest on top, four at most. OFF: none (your messages still arrive).",
      opts = { { 1, "ON" }, { 2, "OFF" } } },
    -- Claude / UI-20 the DOSSIER board
    { "o_dosLook", "OTHER", "INTERFACE", "choice", "Dossier screen",
      "BOARD: where you stand with each realm, side by side - the standing of every realm you have met, what passed between you,"
      .. " the people you know there, what their agents were found asking about you, and their council. CLASSIC: the faction list"
      .. " with the last correspondent's memories.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    -- Claude / UI-21 the INTEL board
    { "o_intelLook", "OTHER", "INTERFACE", "choice", "Intel screen",
      "BOARD: what you know and who is watching, side by side - your agents and their cover, what you have learned and how sure"
      .. " it is, and the foreign agents your counter-intelligence has on file, with who takes each case. CLASSIC: the persons of"
      .. " interest above the intel ledger.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    -- Claude / UI-23 the POWER board
    { "o_powerLook", "OTHER", "INTERFACE", "choice", "Power screen",
      "BOARD: how you measure up, side by side - you and every realm you have met, in public bands (territory, stations, economy,"
      .. " warships), the business you have with each, your stations' own books, the last day's money by cause, and your oaths"
      .. " and the offers on the table. CLASSIC: four columns - owned, standing, trade and sworn.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    -- Claude / UI-CANVAS-14 POWER > PRESSURE (Ken approved 2026-11-08)
    { "o_pressShows", "OTHER", "INTERFACE", "choice", "PRESSURE shows",
      "Which realms POWER > PRESSURE lists. ALL REALMS: every realm with pressure on record, the quiet ones too, so you can see who"
      .. " was warned or sanctioned before. ONLY WHERE SOMETHING STANDS: just the realms with a warning or a sanction in force now."
      .. " Sanctions and patrol stops themselves are governed by ECONOMIC > STATECRAFT and INSPECTIONS.",
      opts = { { 1, "ALL REALMS" }, { 2, "ONLY WHERE SOMETHING STANDS" } } },
    -- Claude / DEC-97 the Officer Corps insignia (Ken 2026-11-04)
    { "o_rankInsignia", "OTHER", "INTERFACE", "choice", "Rank insignia",
      "How an officer's rank is drawn on CORPS and at the head of the officer file. BADGE: a hex badge - ships for the line"
      .. " officers (one, one with the element bar, two, three), stars for flag rank, the Admiral's orbit; silver up to Commander,"
      .. " gold from Captain; amber and dashed while acting. BOARD: a shoulder board, the old stripes at its seam and the same"
      .. " ships or stars along it. STRIPES: the gold sleeve stripes the game used before.",
      opts = { { 1, "BADGE" }, { 2, "BOARD" }, { 3, "STRIPES" } } },
    -- Claude / UI-24 the SETTINGS board
    { "o_setLook", "OTHER", "INTERFACE", "choice", "Settings screen",
      "BOARD: every setting on one page - each tab and its groups counted on the left, one group's rows with their help and"
      .. " controls in the middle with the default marked, and on the right what you changed from the default (with RESET),"
      .. " whether the systems are running, and the erase. CLASSIC: the folding list.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    -- Claude / UI-27 the DOCTRINE board
    { "o_docLook", "OTHER", "INTERFACE", "choice", "Doctrine screen",
      "BOARD: RANKS as the ladder - who holds each rank - beside one rank in full; HONOURS AND AWARDS as two panels - every honour by family with how many of your officers hold it, and the one you"
      .. " pick in full: what it is for, who may award it, what it takes, how it is given, and each holder with the deed on their"
      .. " citation. CLASSIC: the guide with its filters and search. The other DOCTRINE pages are the same either way.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    -- Claude / DEC-8 FACTION PICTURES (Ken 2026-11-04)
    { "o_facPics", "OTHER", "INTERFACE", "choice", "Faction pictures shown on",
      "What each AI faction's own record holds - the hostiles its sensors saw, what its spies brought back, the harms on its"
      .. " record. A debug view: its knowledge, not yours. DEBUG: a page of its own on the DEBUG tab. FLEET: a folding section"
      .. " on the classic FLEET page (MILITARY > TRACKING \"FLEET tab look\" CLASSIC); while the FLEET board is shown it stays on DEBUG.",
      opts = { { 1, "DEBUG" }, { 2, "FLEET" } } },
    -- Claude / UI-19 the INFLUENCE board
    { "p_infLook", "POLITICAL", "COUNCILS", "choice", "Influence screen",
      "BOARD: the councils side by side - every realm's pressure against the line where its council convenes, each sitting and"
      .. " what became of it, the offers that still stand, whose public threats proved hollow and who is tiring of war. CLASSIC:"
      .. " the three folding columns, one realm or sitting at a time.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    -- Claude / UI-17 the FLEET board
    -- FEUDS (Ken 2026-11-08 "Rivals should be ai-ai as well")
    { "m_feuds", "MILITARY", "TRACKING", "bool", "Feuds between other realms' captains",
      "ON: two captains of realms at each other's throats who meet in two or more recorded battles become a feud - the news carries"
      .. " it, and its end when one of them goes down, by his rival's hand or another's. OFF: only your own rivals are kept." },
    { "m_fleetLook", "MILITARY", "TRACKING", "choice", "FLEET tab look",
      "BOARD: the operations room - what waits on you, losses, every officer's operation and state, the order flow in plain outcomes,"
      .. " the enemy picture and your governors and cargo, side by side. CLASSIC: the folding sections, one under another.",
      opts = { { 1, "BOARD" }, { 2, "CLASSIC" } } },
    { "o_dev", "OTHER", "INTERFACE", "bool", "Test commands",
      "Typed in a channel - sim ..., /seedworld, /fleetcheck, /convlimbo - they write test data into your game. OFF: they are refused." },
    { codex = "F7" },   -- CODEX rows: aic_rows_codex.lua (per-lane manifest)
}
-- per-lane manifests (Ken 2026-11-04): Codex's own rows live in aic_rows_codex.lua (AI_Influence.SETTINGS_ROWS_CODEX);
-- each block draws where its { codex = tag } anchor sits. A block with no anchor draws at the end of the list (the end of
-- its group) until it is placed. A missing block or a key listed twice is said loudly and fails settingsgate.
function hub.ExpandLaneRows(rows, lane)
    lane = type(lane) == "table" and lane or {}
    local out, used, seen, problems = {}, {}, {}, {}
    for _, r in ipairs(rows) do
        if type(r) == "table" and r.codex then
            local block = lane[r.codex]
            if type(block) ~= "table" then
                problems[#problems + 1] = "block " .. tostring(r.codex) .. " is missing (aic_rows_codex.lua)"
            else
                used[r.codex] = true
                for _, x in ipairs(block) do out[#out + 1] = x end
            end
        else
            out[#out + 1] = r
        end
    end
    local late = {}
    for tag in pairs(lane) do if not used[tag] then late[#late + 1] = tostring(tag) end end
    table.sort(late)
    for _, tag in ipairs(late) do
        if type(lane[tag]) == "table" then for _, x in ipairs(lane[tag]) do out[#out + 1] = x end end
    end
    for _, r in ipairs(out) do
        local k = type(r) == "table" and r[1]
        if k then
            if seen[k] then problems[#problems + 1] = "key " .. tostring(k) .. " is listed twice" end
            seen[k] = true
        end
    end
    hub.LANE_PROBLEMS, hub.LANE_LATE = problems, late
    if DebugError then
        for _, p in ipairs(problems) do DebugError("[AICHAT][HUB] SETTINGS MANIFEST: " .. p) end
    end
    return out
end
TUNE_ROWS = hub.ExpandLaneRows(TUNE_ROWS, (rawget(_G, "AI_Influence") or {}).SETTINGS_ROWS_CODEX)
hub.TUNE_ROWS = TUNE_ROWS
-- AiLive's laws: shown ALWAYS ON, never switchable, counted with their tab (Ken's laws are features too)
local LAW_ROWS = {
    { "law_officersAsk", "MILITARY", "Officers ask; only you spend",
      "Your officers never spend your money on their own. It moves on your word - an order you give, a governor you appointed, or a repair request you approve. A request is paid to the yard, never to them. Your trading ships still buy and sell for you.", group="FLEET SERVICE" },
    { "law_thinkHonest", "OTHER", "Nothing is decided for anyone who may not think",
      "When the galaxy's allowance is spent, a council waits, a commander keeps orders, and the news holds its items. Nothing is decided in anyone's name."
      .. " Your own conversations and narrowly owed work remain separate.", group="THINKING" },
    { "law_payConfirm", "ECONOMIC", "A payment needs a second press", "Nobody takes your money on a word: every payment waits for your second press." },
    { "law_ownCrew", "ECONOMIC", "Your own crew never bill you", "Your officers and crew carry out your orders; they never bill you for them. They may ask for a yard repair through your requests, never money for themselves." },
    { "law_signer", "ECONOMIC", "Only a realm's voice signs for it",   -- F1 (Ken 2026-10-27, aic_negsign.lua)
      "At the negotiating table only a realm's representative, or its council, signs for it. Anyone else can carry your terms to"
      .. " their council, which decides - you are told when they answer." },
    { "law_ledger", "ECONOMIC", "Every credit AiLive moves is written down",
      "Every payment, reward, tribute and sale AiLive makes is written to your money ledger, with who and why." },
    { "law_rewardTreasury", "ECONOMIC", "Rewards come from the issuer's treasury",
      "A contract's reward is paid by the faction that posted it, out of its own treasury - never conjured. A faction posts only what"
      .. " it can fund, and if its treasury runs short by the time you finish, it pays what it can and tells you so. This holds"
      .. " with Faction treasuries OFF too. Any unpaid earned balance remains owed and is retried hourly; an accepted goods collection"
      .. " pauses cash retries until collection ends. Goods reduce the debt only when received.", group = "CONTRACTS" },
    { "law_loanTreasury", "ECONOMIC", "A loan is paid from the lender's treasury",
      "Every credit a lender gives you comes out of its reserve, stays out of it while you owe it, and goes back in as you repay -"
      .. " none is made from nothing. A lender whose treasury cannot be read does not lend.", group = "LOANS" },
    { "law_inspLegal", "ECONOMIC", "A patrol never takes what the law allows",
      "Only wares illegal in that space - by that faction's law and your licences - are ever fined, confiscated or jettisoned." },   -- #896
    { "law_noFalseClaim", "MILITARY", "Officers never claim a refused order",
      "When the game refuses an order, your officer tells you so - they never report it carried out." },
    { "law_lossAnnounced", "MILITARY", "Every loss AiLive causes is announced",
      "Whatever you lose to something AiLive does - espionage, poaching, a defection - is reported to you: who, what and why." },
    -- #898 the grounds ledger's laws (POLITICAL > LAWS)
    { "law_harmSeen", "POLITICAL", "A realm acts only on what its people saw",
      "No council warns, sanctions or threatens over a rumour. Every harm it names was seen by its own people or traced from what they"
      .. " saw - or, only if \"What counts as a harm\" allows it, reported by an agent it can name." },
    { "law_harmNamed", "POLITICAL", "Every harm names who and when",
      "A harm with no one to blame is remembered as a loss to unknown hands, and is never held against anyone." },
    { "law_harmObey", "POLITICAL", "Obeying is never a wrong",
      "A realm that ends a pact or stops a trade because a council demanded it, or because it lost a station, has wronged no one by it." },
    { "law_saves", "OTHER", "Saves are guarded",
      "No record is written before it has been read, every record is kept in a backup journal, and one that fails its check is kept"
      .. " and flagged - never thrown away." },
}
hub.LAW_ROWS = LAW_ROWS
local UNAVAIL = "UNAVAILABLE"
-- pure: one knob's row. Reads the live value through aic_tune.lua (nil = unavailable); never caches it.
-- #898 fix pass (laws review #1): a row whose engine lever does not record yet (aic_harms.lua A.HARMS.LEVERS) is not drawn and not
-- counted - it would change nothing in the game
function hub.tuneShown(br, r)
    if not r.lever then return true end
    local H = br and rawget(br, "HARMS")
    return type(H) == "table" and type(H.LEVERS) == "table" and H.LEVERS[r.lever] == true
end
-- #105 (UI audit): a row that does nothing while its master switch is OFF says so instead of looking live (both settings pages draw
-- it.inactive in place of the control). child key -> master key; the master's own label names it.
hub.TUNE_DEPENDS = {
    e_supplyPrem = "e_supplyOn", e_supplyShorts = "e_supplyOn", e_supplyMax = "e_supplyOn",
    e_errandMax = "e_errands", e_errandSize = "e_errands", e_errandTop = "e_errands",
    e_sancHours = "e_econOn", e_sancMax = "e_econOn", e_sancSour = "e_econOn", e_sancQuiet = "e_econOn", e_groundH = "e_econOn",
    e_groundMin = "e_econOn", e_stackN = "e_econOn", e_stackVal = "e_econOn", e_afterPeace = "e_econOn", e_maxOnTarget = "e_econOn",
    e_familyH = "e_econOn", e_piracy = "e_econOn", e_police = "e_econOn", e_yards = "e_econOn", e_contest = "e_econOn", e_foothold = "e_econOn",
    e_loanWho = "e_loanOn", e_loanShare = "e_loanOn", e_loanRate = "e_loanOn", e_loanTerm = "e_loanOn", e_loanPeriod = "e_loanOn",
    e_loanMisses = "e_loanOn", e_loanMax = "e_loanOn", e_loanDefault = "e_loanOn", e_loanHear = "e_loanOn", e_loanLoss = "e_loanOn",
    e_twReach = "e_twRaids",
    e_tradeTalks = "e_tradeCouncil",   -- TRADE-TALKS-1: no council, no bargaining
    e_convoyEscort = "e_tradeCouncil",   -- build 1028: no council, no pact convoys to escort
}
hub.TUNE_MASTER_LABEL = { e_supplyOn = "Supply contracts", e_errands = "Station managers offer errands", e_econOn = "Councils use economic pressure",
    e_loanOn = "Loans", e_twRaids = "Raids on supply lines", e_tradeCouncil = "Allied trade councils" }
function hub.tuneItem(br, r)
    local key, kind = r[1], r[4]
    local function cur() if br and br.TuneGet then return br.TuneGet(key) end; return nil end
    local it = { id = key, tune = key, cat = r[2], group = r[3], kind = kind, label = r[5], note = r[6], confirmOff = r.confirmOff }
    local master = hub.TUNE_DEPENDS[key]
    if master then
        it.inactive = function()
            if not (br and br.TuneGet) or br.TuneGet(master) ~= false then return nil end
            return (hub.TUNE_MASTER_LABEL[master] or master) .. " is OFF - this changes nothing until it is ON."
        end
    end
    if kind == "bool" then
        it.get = cur
        it.set = function(v) if br and br.TuneSet then br.TuneSet(key, v) end end
    elseif kind == "step" then
        it.get = cur
        it.text = function() local v = cur(); if v == nil then return UNAVAIL end; return (r.fmt or plain)(v) end
        it.step = function(d) if br and br.TuneStep then br.TuneStep(key, d) end end
        it.canStep = function(d) if not (br and br.TuneNext) then return true end; return br.TuneNext(key, d) ~= nil end   -- at its end: dimmed
        it.fmt = r.fmt or plain   -- UI-24 the SETTINGS board says a default in the row's own words
    elseif kind == "text" then
        -- CLAUDE LOCAL-ADDR-1: a typed value - the open row shows an edit box; set() says whether it was taken
        it.get = cur
        it.text = function() local v = cur(); if v == nil then return UNAVAIL end; v = tostring(v); return (v == "") and "NOT SET" or v end
        it.set = function(v) if br and br.TuneSet then return br.TuneSet(key, v) end; return false end
        -- RU: the row's own default (aic_tune TuneDefault), for the DEFAULT button next to the edit box
        it.reset = function() if br and br.TuneSet and br.TuneDefault then return br.TuneSet(key, br.TuneDefault(key)) end; return false end
    else
        it.opts = {}
        for _, o in ipairs(r.opts or {}) do it.opts[#it.opts + 1] = { id = tostring(o[1]), text = o[2] } end
        it.get = function() local v = cur(); if v == nil then return nil end; return tostring(v) end
        it.text = function()
            local v = cur()
            if v == nil then return UNAVAIL end
            for _, o in ipairs(r.opts or {}) do if tostring(o[1]) == tostring(v) or (tonumber(v) and tonumber(o[1]) == tonumber(v)) then return o[2] end end
            if r.customFmt then return r.customFmt(v) end
            return string.upper(tostring(v))   -- a value no option names (a save's OPENROUTER) still reads like the rest
        end
        it.set = function(v) if br and br.TuneSet then br.TuneSet(key, v) end end
    end
    if r.live then local ok,v=pcall(r.live,br);if ok and v and v~="" then it.note=it.note.." "..v end end
    local name=br and br.TuneMasterName and br.TuneMasterName(key)
    if it.text then
        local base=it.text
        it.text=function()
            local v=base()
            if name then
                local n=br.TuneOverrideCount(name)
                if n>0 then v=v.." ("..n.." changed by you)" end
                local s=br._tuneMasterStatus
                if s and s.name==name then
                    v=v..(s.waiting and " - WAITING FOR GAME" or (" - "..s.changed.." changed, "..s.kept.." kept"))
                end
            elseif br and br.TuneIsOverride and br.TuneIsOverride(key) then v=v.." - YOUR CHOICE" end
            return v
        end
    end
    if name and br.TuneFollow then it.follow=function() return br.TuneFollow(name) end end
    return it
end

-- pure: every setting, in its category. kind: bool (get/set), step (get/text/step), choice (get/text/opts/set), key, law (get only)
function hub.settingsItems(br, toggles)
    local out = {}
    local function add(it) out[#out + 1] = it end
    if not br then return out end
    local function mins(v) return tostring(math.floor((tonumber(v) or 0) / 60)) .. " min" end
    -- POLITICAL: the faction leaders. Audit defect 7: these rows are always listed, read live; a module that did not load
    -- shows them as unavailable (get = nil) instead of the tab silently losing them.
    local function scfg() local c = br.STRAT_CFG; return (type(c) == "table" and br.StratCfgSet and br.StratCfgStep) and c or nil end
    local function sval(k) local c = scfg(); return c and c[k] end
    local function sstep(k) return function(d) if scfg() then br.StratCfgStep(k, d) end end end
    -- CLAUDE #105 (UI audit): at its end a direction is dimmed - the press did nothing, silently (StratCfgClamp's own range)
    local function scan(k) return function(d) local r = br.STRAT_CFG_RANGE and br.STRAT_CFG_RANGE[k]; local v = tonumber(sval(k))
        if not (r and v) then return true end; return (d < 0 and v > r.min) or (d > 0 and v < r.max) end end
    add({ id = "s_enabled", cat = "POLITICAL", label = "Faction councils", kind = "bool",
          note = "Faction leaders decide war, peace, alliances and ultimatums; each council is one call to Player2 (it uses tokens)."
              .. " OFF: no council sits - relations still drift with war weariness and chance, as before councils existed.",   -- defect 5
          get = function() return sval("enabled") end, set = function(v) if scfg() then br.StratCfgSet("enabled", v) end end })
    add({ id = "s_gap", cat = "POLITICAL", label = "Time between councils", kind = "step", get = function() return sval("gap") end,
          text = function() return mins(sval("gap")) end, note = "Galaxy-wide: never more often than this.", step = sstep("gap"), canStep = scan("gap") })
    add({ id = "s_jitter", cat = "POLITICAL", label = "Random extra wait", kind = "step", get = function() return sval("jitter") end,
          text = function() return "up to " .. mins(sval("jitter")) end, note = "Added on top, so councils do not fall on a fixed beat.", step = sstep("jitter"), canStep = scan("jitter") })
    -- CLAUDE DEC-116 (Ken 2026-11-07 "every 8 hours ... a configurable setting"): Codex's cadence owner keeps the same key and store
    add({ id = "s_spacing", cat = "POLITICAL", label = "A realm sits every", kind = "step", get = function() return sval("spacing") end, def = 28800,
          text = function() local v = tonumber(sval("spacing")); return v and (math.floor(v / 3600 + 0.5) .. " h") or "-" end,
          fmt = function(v) v = tonumber(v); return v and (math.floor(v / 3600 + 0.5) .. " h") or "-" end,   -- live #1107b382: 'default 28800
          note = "Each realm's regular council sits no more often than this, so fleets can move and battles happen between its decisions."
              .. " A big blow - a sector lost, war declared on it, an ultimatum delivered to it, two capital ships lost in one battle - can call"
              .. " an emergency sitting two hours after its last. Fewer sittings think less (fewer calls to Player2).",
          step = sstep("spacing"), canStep = function(d) local v = tonumber(sval("spacing")); if not v then return true end
              return (d < 0 and v > 14400) or (d > 0 and v < 86400) end })   -- CLAUDE #105: aic_strategy COUNCIL_SPACING runs 4 h to 24 h
    add({ id = "s_thresh", cat = "POLITICAL", label = "What it takes to convene", kind = "step", get = function() return sval("thresh") end,
          text = function() return tostring(sval("thresh")) end, note = "Higher = only big events (a sector lost, a war) wake a leader.", step = sstep("thresh"), canStep = scan("thresh") })
    -- CODEX DEC125 / AGENT-WAYS: required metadata only; Claude owns the screen.
    add({ id = "s_reviewUnread", cat = "POLITICAL", group = "COUNCILS", label = "Review full council journals", kind = "bool",
          def = true,   -- CLAUDE (AGENT-WAYS, live #1106b357): its built value, so the board marks it, lists it when changed and can RESET it
          get = function() return sval("reviewUnread") end,
          note = "ON: when unread reports fill a journal, its council may review them within the normal hourly allowance, global wait and faction spacing."
              .. " OFF: reports wait for an ordinarily triggered council. Faction councils OFF holds both modes. Unread reports remain recorded.",
          set = function(v) if scfg() then br.StratCfgSet("reviewUnread", v) end end })
    -- END CODEX DEC125
    add({ id = "s_reinforce", cat = "MILITARY", label = "Leaders reinforce the front", kind = "bool",
          def = true,   -- 498 (Codex H4 984bdad4, Ken DEC-161 (4)): its built value is ON - the board marks it, lists it when changed and can RESET it
          note = "At war, a leader may pull spare warships out of quiet sectors and send them where the fighting is. Each quiet sector keeps a garrison; borrowed ships go home when the war ends.",
          get = function() local c = scfg(); if not c then return nil end; return c.reinforce == true end,
          set = function(v) if scfg() then br.StratCfgSet("reinforce", v) end end })
    -- #766e beside it: where a front may be. Read live (unavailable while aic_fronts.lua is not running - defect 7)
    add({ id = "fronts", cat = "MILITARY", group = "AI FORCES", label = "War fronts", kind = "bool",
          note = "A war's front is wherever two realms at war lose ships or stations to each other - not only where a great battle"
              .. " was fought - and a leader may send reserves there. A ship launched since is counted within 10 minutes, and"
              .. " turned back ON the count starts within 10 minutes. OFF: only a named battle makes a front.",
          get = function() if not br.FrontFor then return nil end; return br.FRONTS_ON ~= false end,
          set = function(v) hub.setFronts(v) end })
    -- the six systems (defect 2: the channel command each one also answers to is shown with it). Defect 7: with no list from
    -- aic_uix.lua (HubToggles missing or failed) the six are still listed - from SYS_ROWS - and read UNAVAILABLE
    local sysLive = (type(toggles) == "table" and #toggles > 0) and toggles or nil
    for _, tg in ipairs(sysLive or SYS_ROWS) do
        local key = tg.key
        -- CLAUDE #105 (UI audit): contagion OFF purges every outbreak and lifts every quarantine at once - it arms first
        add({ id = "sys_" .. key, cat = SYS_CAT[key] or "OTHER", label = tg.label, kind = "bool",
              confirmOff = (key == "plague") and "AGAIN: END ALL" or nil,
              note = tostring(tg.note or "") .. ((key == "plague") and " OFF ends every outbreak and quarantine at once - press OFF twice." or "")
                  .. ((tg.cmd and tg.cmd ~= "") and (" In a channel: " .. tg.cmd .. ".") or ""),
              get = function() if not sysLive then return nil end; return tg.on end, set = function(v) hub.setSystem(key, v) end })
    end
    -- SOCIAL: how long people remember (#840). Defect 3: a span typed in a channel ("memory 45") is listed as its own option
    local spanOpts, spanCur = MEM_OPTS, tostring(math.floor(tonumber(br.MEM_SPAN) or 0))
    do
        local hit = false
        for _, o in ipairs(MEM_OPTS) do if o.id == spanCur then hit = true end end
        if not hit then
            spanOpts = {}
            for _, o in ipairs(MEM_OPTS) do
                if o.id ~= "0" and tonumber(o.id) > tonumber(spanCur) and not hit then spanOpts[#spanOpts + 1] = { id = spanCur, text = spanCur .. ((spanCur == "1") and " HOUR" or " HOURS") }; hit = true end
                if o.id == "0" and not hit then spanOpts[#spanOpts + 1] = { id = spanCur, text = spanCur .. ((spanCur == "1") and " HOUR" or " HOURS") }; hit = true end
                spanOpts[#spanOpts + 1] = o
            end
        end
    end
    add({ id = "memspan", cat = "SOCIAL", label = "Memory span", kind = "choice", opts = spanOpts,
          get = function() return tostring(tonumber(br.MEM_SPAN) or 0) end,
          text = function() local n = tonumber(br.MEM_SPAN) or 0; return n == 0 and "FOREVER" or (n .. ((n == 1) and " HOUR" or " HOURS")) end,   -- sweep 234: "memory 1" reads 1 HOUR
          note = "FOREVER (the default): nothing fades because time passed - being away, or SETA, costs no one their memory of you."
              .. " Only when a person's mind is nearly full is their oldest small talk condensed into a short summary, the originals"
              .. " kept in their archive, where Long memory still finds them. What you went through together, what passed between"
              .. " you, promises, careers, inquiries and rivalries are kept first. A span in hours makes memories fade with play"
              .. " time instead: condensed from half the span, the small ones moved to the archive past it.",
          set = function(v) hub.setMemSpan(v) end })
    add({ id = "ltm", cat = "SOCIAL", label = "Long memory", kind = "choice", opts = LTM_OPTS,
          get = function() return tostring(br.LongMemory and br.LongMemory() or 2) end,
          text = function() return ({ [0] = "OFF", "KEYWORD", "FULL" })[br.LongMemory and br.LongMemory() or 2] end,
          note = "What a person can recall beyond the conversation at hand. FULL: their archive is searched by meaning and by words."
              .. " KEYWORD: by words only - no extra network calls. OFF: only their active memory. Nothing is deleted either way:"
              .. " the archive keeps everything, and switching back finds it all.",
          set = function(v) hub.setLongMemory(v) end })
    add({ id = "memdepth", cat = "SOCIAL", label = "Memory depth", kind = "choice", opts = DEPTH_OPTS,
          get = function() return tostring(math.max(1, math.min(4, tonumber(br.MEM_DEPTH) or 4))) end,
          text = function() return ({ "LIGHT", "STANDARD", "DEEP", "EVERYTHING" })[math.max(1, math.min(4, tonumber(br.MEM_DEPTH) or 4))] end,
          note = "How far back each person's archive reaches: about 360 / 720 / 1,400 lines of what was said and what left"
              .. " their active memory, or EVERYTHING: nothing is ever dropped. It is only text: thousands of lines add a megabyte or so to the save. Lowered, the oldest pages past the new depth go as new ones are written.",
          set = function(v) hub.setMemDepth(v) end })
    add({ id = "recall", cat = "SOCIAL", label = "Recall focus", kind = "choice", opts = FOCUS_OPTS,
          get = function() return tostring(br.RecallFocus and br.RecallFocus() or 2) end,
          text = function() return ({ "STRICT", "NORMAL", "LOOSE" })[br.RecallFocus and br.RecallFocus() or 2] end,
          note = "How closely what a person recalls from their archive must touch what is being said. STRICT: only what is plainly"
              .. " on the matter. NORMAL: what clearly bears on it. LOOSE: more of the past comes back, some of it beside the point."
              .. " Nothing is deleted either way.",
          set = function(v) hub.setRecallFocus(v) end })
    -- OTHER: comms range (#822)
    add({ id = "range", cat = "OTHER", label = "Comms range", kind = "choice", opts = RANGE_OPTS,
          get = function() return tostring(tonumber(br.RANGE_MODE) or 0) end,
          text = function() return RANGE_OPTS[(tonumber(br.RANGE_MODE) or 0) + 1].text end,
          note = "OFF: talk to anyone, anywhere. ON: only to people in your own sector; anyone else needs a courier, one of your pilots"
              .. " who flies there with your message. SATELLITE: your own sector, plus every sector where you hold a station or a satellite.",
          set = function(v) hub.setRange(v) end })
    add({ id = "selfdef", cat = "MILITARY", label = "Standing orders: self-defence", kind = "choice", opts = SELFDEF_OPTS,
          get = function() return tostring(math.max(0, math.min(2, tonumber(br.SELFDEF_MODE) or 2))) end,
          text = function() return SELFDEF_OPTS[math.max(0, math.min(2, tonumber(br.SELFDEF_MODE) or 2)) + 1].text end,
          note = "Ships at rest, and a wing whose leader cannot lead it, defend themselves under your standing orders."
              .. " RETURN FIRE: once any ship of the group is fired on. ENGAGE IN RANGE: also when an enemy warship closes to weapons range."
              .. " Outgunned and fired on, a ship pulls back; a ship below 30% hull withdraws and stays clear. OFF: they wait for your word."
              .. " Your own orders always stand.",
          set = function(v) hub.setSelfDef(v) end })
    -- #894 S2 MILITARY > INITIATIVE: the officers' decision under fire (aic_sa.lua; read live from br.SA_CFG, written through
    -- br.SaSet; listed and UNAVAILABLE while aic_sa.lua is not running - defect 7)
    do
        local function sa() local c = br.SA_CFG; if type(c) == "table" and br.SaSet then return c end end
        local COOL_OPTS = { { id = "300", text = "5 MIN" }, { id = "420", text = "7 MIN" }, { id = "600", text = "10 MIN" } }
        local UNO_OPTS = { { id = "60", text = "60 S" }, { id = "120", text = "120 S" }, { id = "300", text = "300 S" }, { id = "0", text = "WAIT FOR YOUR WORD" } }
        local function optText(opts, v) for _, o in ipairs(opts) do if o.id == tostring(v) then return o.text end end return tostring(v) end
        add({ id = "sa_on", cat = "MILITARY", group = "INITIATIVE", label = "Officers take the initiative under fire", kind = "bool",
              get = function() local c = sa(); if not c then return nil end; return c.on ~= false end,
              note = "A Commander or more senior officer whose ships come under fire, or who is fired on themselves, weighs the fight - where their"
                  .. " ships are, their strength against the enemy's, their orders - and chooses how to lead it, calls their superior or you, or leaves"
                  .. " it to standing orders, and reports up the chain. Each decision is one call to Player2 (it uses tokens). Your own orders"
                  .. " always stand. OFF: ships keep to their standing orders; no officer decides for them, and an officer's fight or"
                  .. " defence already under way ends (a withdrawal finishes).",
              set = function(v) if br.SaSet then br.SaSet("on", v) end end })
        add({ id = "sa_cool", cat = "MILITARY", group = "INITIATIVE", label = "Decision cooldown", kind = "choice", opts = COOL_OPTS,
              get = function() local c = sa(); if not c then return nil end; return tostring(c.cool) end,
              text = function() return optText(COOL_OPTS, sa().cool) end,
              note = "Once an officer decides, the same fight is not taken up again for this long - unless the officer loses a ship, a subordinate"
                  .. " calls for support, or the officer is fired on in another sector (once each).",
              set = function(v) if br.SaSet then br.SaSet("cool", v) end end })
        add({ id = "sa_budget", cat = "MILITARY", group = "INITIATIVE", label = "Decisions under fire per 10 minutes", kind = "step",
              get = function() local c = sa(); if not c then return nil end; return c.budget end,
              text = function() local n = sa().budget; return n .. ((n == 1) and " DECISION" or " DECISIONS") end,
              canStep = function(d) local n = (sa() or {}).budget or 6; return (d < 0 and n > 2) or (d > 0 and n < 12) end,
              note = "The most decisions across your whole fleet in any ten minutes. More fights wait their turn; one still waiting after a"
                  .. " minute and a half is dropped, and the ships keep to their standing orders.",
              step = function(d) local c = sa(); if c then br.SaSet("budget", (tonumber(c.budget) or 6) + d) end end })
        add({ id = "sa_unodir", cat = "MILITARY", group = "INITIATIVE", label = "Unless otherwise directed", kind = "choice", opts = UNO_OPTS,
              get = function() local c = sa(); if not c then return nil end; return tostring(c.unodir) end,
              text = function() return optText(UNO_OPTS, sa().unodir) end,
              note = "Before the shooting starts, an officer who needs their superior's approval recommends instead. Unless it is countermanded it"
                  .. " is carried out after this long - countermand by giving those ships an order yourself, or type /belay in the chat. Once"
                  .. " fired on they act at once. WAIT FOR YOUR WORD: nothing is carried out until you type /approve.",
              set = function(v) if br.SaSet then br.SaSet("unodir", v) end end })
        add({ id = "sa_ally", cat = "MILITARY", group = "INITIATIVE", label = "Defend allied stations", kind = "bool",
              get = function() local c = sa(); if not c then return nil end; return c.ally == true end,
              note = "ON: an officer may choose to defend a friendly faction's station when your enemies attack it in their sector. OFF: only your own stations.",
              set = function(v) if br.SaSet then br.SaSet("ally", v) end end })
    end
    -- MILITARY: the officer corps and who is tracked
    local cst = br._corps
    -- defect 7: listed whether or not the corps has loaded; unavailable until it has
    add({ id = "c_estab", cat = "MILITARY", label = "Promotions need an open billet", kind = "bool",
          note = "A rank is granted only into a billet the Fleet's establishment has open; it grows with your fleet. OFF = rank is unlimited. Not even a field promotion makes a rank the establishment does not have.",
          get = function() local c = br._corps; if type(c) ~= "table" or not br.CorpsSetEstabGate then return nil end; return c.estabGate ~= false end,
          set = function(v) if br.CorpsSetEstabGate then br.CorpsSetEstabGate(v) end end })
    -- #886 K1 how far one field promotion reaches (the commander's discretion over the record, one step at a time by default)
    if type(cst) == "table" and br.CorpsSetFieldSteps and br.FieldPromoSteps then
        add({ id = "c_fieldsteps", cat = "MILITARY", label = "Field promotion reaches", kind = "step",
              text = function() local n = br.FieldPromoSteps(); return n .. ((n == 1) and " RANK" or " RANKS") end,
              note = "How many ranks above their present rank one field promotion can make an officer - acting in the rank until their record meets it. No second field promotion while they are still acting.",
              step = function(d) br.CorpsSetFieldSteps(d) end,
              canStep = function(d) local n = tonumber(br.FieldPromoSteps()) or 1; return (d < 0 and n > 1) or (d > 0 and n < 6) end })   -- CLAUDE #105: 1-6
    end
    -- #878 superiors look after their officers' careers (SPEC-878)
    do   -- defect 7: always listed; unavailable until the corps and the career module are up
        local function ccfg() local c = br._corps; if type(c) == "table" and br.CareerSetCfg and br.CareerCfg then return c end end
        local COPTS = { { id = "off", text = "OFF" }, { id = "advise", text = "ADVISE" }, { id = "act", text = "ACT" } }
        add({ id = "c_career", cat = "MILITARY", label = "Superiors look after careers", kind = "choice", opts = COPTS,
              get = function() local c = ccfg(); if not c then return nil end; return (br.CareerCfg(c)) end,
              text = function() local m = br.CareerCfg(ccfg()); return string.upper(m) end,
              note = "Every so often a commander looks at the officers under them - what each still needs for the next rank - and the empty seats of their command."
                  .. " ADVISE: they propose postings and recommend promotions; they wait for you in the Orders of the Day. ACT: they may also order an idle"
                  .. " officer's ship on a reconnaissance toward it (a skilled pilot sweeps their own sector; a junior scouts the next sector over) - never a ship you tasked. They never appoint, promote or relieve anyone. OFF: you track it yourself.",
              set = function(v) if ccfg() then br.CareerSetCfg(v, nil) end end })
        add({ id = "c_reach", cat = "MILITARY", label = "How far down they look", kind = "step",
              get = function() local c = ccfg(); if not c then return nil end; local _, r = br.CareerCfg(c); return r end,
              text = function() local _, r = br.CareerCfg(ccfg()); return r .. ((r == 1) and " LEVEL" or " LEVELS") end,
              note = "With ANY SEATED SUPERIOR: 1 - a commander looks only at the seats directly under theirs; 3 - three levels down their chain.",
              step = function(d) local c = ccfg(); if not c then return end; local _, r = br.CareerCfg(c); br.CareerSetCfg(nil, r + d) end,
              canStep = function(d) local c = ccfg(); if not c then return true end; local _, r = br.CareerCfg(c); r = tonumber(r) or 3
                  return (d < 0 and r > 1) or (d > 0 and r < 3) end })   -- CLAUDE #105: CareerSetCfg clamps reach to 1-3
        -- SPEC-CAREER-02 CM1 (Ken 2026-10-29: "Reporting senior + office")
        local WOPTS = { { id = "senior", text = "A REPORTING SENIOR" }, { id = "any", text = "ANY SEATED SUPERIOR" },
                        { id = "cm", text = "THE CAREER MANAGER ONLY" } }   -- CM2
        add({ id = "c_careerWho", cat = "MILITARY", label = "Who looks after careers", kind = "choice", opts = WOPTS,
              get = function() local c = ccfg(); if not c then return nil end; local _, _, _, _, w = br.CareerCfg(c); return w end,
              text = function() local _, _, _, _, w = br.CareerCfg(ccfg()); return (w == "any") and "ANY SEATED SUPERIOR" or ((w == "cm") and "THE CAREER MANAGER ONLY") or "A REPORTING SENIOR" end,
              note = "A REPORTING SENIOR: an officer's career is looked after by the nearest commander above them who holds a Task Group or higher"
                  .. " command and outranks them - an Element's leader does not manage their wingmen. ANY SEATED SUPERIOR: anyone holding a seat"
                  .. " above them, as far down as the setting below. THE CAREER MANAGER ONLY: the Fleet Career Manager you appoint in an"
                  .. " officer's file looks after everyone; while the office is vacant, as A REPORTING SENIOR.",
              set = function(v) if ccfg() then br.CareerSetCfg(nil, nil, v, nil) end end })
        -- SPEC-CAREER-02 CM2 (Ken 2026-10-29: DUAL-HATTED by default, a full-time SHORE POST selectable)
        local MOPTS = { { id = "dual", text = "DUAL-HATTED" }, { id = "shore", text = "A SHORE POST" } }
        add({ id = "c_careerOffice", cat = "MILITARY", label = "The Career Manager is", kind = "choice", opts = MOPTS,
              get = function() local c = ccfg(); if not c or not br.CareerOfficeShore then return nil end; return br.CareerOfficeShore(c) and "shore" or "dual" end,
              text = function() return (br.CareerOfficeShore and br.CareerOfficeShore(ccfg())) and "A SHORE POST" or "DUAL-HATTED" end,
              note = "The Fleet Career Manager you appoint in an officer's file proposes every posting and looks after the officers with no"
                  .. " reporting senior. DUAL-HATTED: they keep their post and ship. A SHORE POST: appointing them takes them out of their post,"
                  .. " which falls to the next in line.",
              set = function(v) if ccfg() and br.CareerSetOfficeShore then br.CareerSetOfficeShore(v) end end })
        local OOPTS = { { id = "on", text = "ON" }, { id = "off", text = "OFF" } }   -- SPEC-CAREER-02 CM3a
        add({ id = "c_careerOps", cat = "MILITARY", label = "Career missions: operations", kind = "choice", opts = OOPTS,
              get = function() local c = ccfg(); if not c or not br.CareerOpsOn then return nil end; return br.CareerOpsOn(c) and "on" or "off" end,
              text = function() return (br.CareerOpsOn and br.CareerOpsOn(ccfg())) and "ON" or "OFF" end,
              note = "ON: an officer who commands ships and still needs a decoration is given an operation by their superior - a short mission"
                  .. " to hold and patrol their sector with their ships, which they plan themselves and which earns their first operation's medal when"
                  .. " their review calls it done. A reconnaissance is still given for a reconnaissance gap. OFF: reconnaissance only, as before.",
              set = function(v) if ccfg() and br.CareerSetOps then br.CareerSetOps(v ~= "off") end end })
        local LOPTS = { { id = "on", text = "ADVICE" }, { id = "off", text = "OFF" } }   -- SPEC-CAREER-02 CM3c
        add({ id = "c_careerLogi", cat = "MILITARY", label = "Career missions: logistics", kind = "choice", opts = LOPTS,
              get = function() local c = ccfg(); if not c or not br.CareerLogiOn then return nil end; return br.CareerLogiOn(c) and "on" or "off" end,
              text = function() return (br.CareerLogiOn and br.CareerLogiOn(ccfg())) and "ADVICE" or "OFF" end,
              note = "ADVICE: an idle miner's officer who still needs logistics runs for their next rank may be advised on a mining run in their own"
                  .. " sector - one hold, nothing bought or sold; nothing moves until you confirm. Trade runs are never offered: they spend"
                  .. " your money, and officers never spend. OFF: never advised.",
              set = function(v) if ccfg() and br.CareerSetLogi then br.CareerSetLogi(v ~= "off") end end })
        add({ id = "c_careerFront", cat = "MILITARY", label = "Career missions: front advice", kind = "choice", opts = OOPTS,   -- CM3b
              get = function() local c = ccfg(); if not c or not br.CareerFrontOn then return nil end; return br.CareerFrontOn(c) and "on" or "off" end,
              text = function() return (br.CareerFrontOn and br.CareerFrontOn(ccfg())) and "ON" or "OFF" end,
              note = "ON: a superior may ADVISE posting an officer who still needs a decoration to where your enemies have been fighting in"
                  .. " the last day - the risk is stated from the battles' own losses, and nothing moves until you confirm (then a 30-minute"
                  .. " patrol there). OFF: never advised.",
              set = function(v) if ccfg() and br.CareerSetFront then br.CareerSetFront(v ~= "off") end end })
        add({ id = "c_careerRest", cat = "MILITARY", label = "An officer is put forward again after", kind = "step",
              get = function() local c = ccfg(); if not c then return nil end; local _, _, _, r = br.CareerCfg(c); return r end,
              text = function() local _, _, _, r = br.CareerCfg(ccfg()); return (r == 0) and "AT ONCE" or (r .. ((r == 1) and " HOUR" or " HOURS")) end,
              note = "Only one career item about an officer is ever open - a task, advice, a posting or a promotion. Once it is settled (done,"
                  .. " failed, dismissed or lapsed), nobody puts them forward again for this many game hours.",
              step = function(d) local c = ccfg(); if not c then return end; local _, _, _, r = br.CareerCfg(c); br.CareerSetCfg(nil, nil, nil, r + d) end })
    end
    -- #886/#887 S1 THE ADMIRAL'S ORDER (aic_personnel.lua; kept with the corps, per save). Always listed; unavailable until the
    -- corps and the personnel module are up (defect 7)
    do
        local function pcfg() if br.PersonnelCfg and br.PersonnelSetCfg then return br.PersonnelCfg() end end
        add({ id = "j_hear", cat = "MILITARY", group = "HONOURS AND JUSTICE", label = "Hear them before an order takes effect", kind = "bool",
              get = function() local c = pcfg(); if not c then return nil end; return c.hear == true end,
              note = "ON: an order to reduce, relieve or bar an officer waits for their answer; you then give it again. OFF: it takes effect at once,"
                  .. " and their answer goes on their record. Either way the order is yours to give - their answer is one call to Player2 (it uses tokens).",
              set = function(v) if br.PersonnelSetCfg then br.PersonnelSetCfg("hear", v) end end })
        local BOPTS = { { id = "6", text = "6 SERVICE DAYS" }, { id = "12", text = "12 SERVICE DAYS" }, { id = "24", text = "24 SERVICE DAYS" }, { id = "48", text = "48 SERVICE DAYS" } }
        add({ id = "j_bar", cat = "MILITARY", group = "HONOURS AND JUSTICE", label = "Bar in the standard order", kind = "choice", opts = BOPTS,
              get = function() local c = pcfg(); if not c then return nil end; return tostring(c.bar) end,
              text = function() return tostring(pcfg().bar) .. " SERVICE DAYS" end,
              note = "How long REDUCE TO LIEUTENANT, TAKE THE SHIP, OUT OF THE CHAIN bars an officer from promotion and posting (a service day"
                  .. " is one hour of play). Any order can still set its own bar, and you can lift a bar from their file.",
              set = function(v) if br.PersonnelSetCfg then br.PersonnelSetCfg("bar", v) end end })
    end
    -- defect 7: the tracking rows are always listed, read live (unavailable while aic_track.lua is not running).
    -- Defect 6: AI faction officers OFF also stops their captains' battle confidence and your rivals among them - said so.
    local function tc() local c = br.TRACK_CFG; return (type(c) == "table" and br.TrackSet and br.TrackStep) and c or nil end
    local function tv(k) local c = tc(); return c and c[k] end
    local function tstep(k) return function(d) if tc() then br.TrackStep(k, d) end end end
    -- CLAUDE #105: dimmed at the ends of TrackClamp's range
    local function tcan(k) return function(d) local r = br.TRACK_RANGE and br.TRACK_RANGE[k]; local v = tonumber(tv(k))
        if not (r and v) then return true end; return (d < 0 and v > r.min) or (d > 0 and v < r.max) end end
    add({ id = "t_player", cat = "MILITARY", label = "Your officers' careers", kind = "bool",
          note = "Careers for your own officers: the Officer Corps, honours, postings, succession.",
          get = function() return tv("player") end, set = function(v) if tc() then br.TrackSet("player", v) end end })
    add({ id = "t_playerMax", cat = "MILITARY", label = "How many of your officers", kind = "step", get = function() return tv("playerMax") end,
          text = function() return ((tonumber(tv("playerMax")) or 0) > 0) and tostring(tv("playerMax")) or "ALL" end,
          note = "ALL = every one of them (up to 120). With a limit, those commanding the most ships are kept first.",
          step = tstep("playerMax"), canStep = tcan("playerMax") })
    local ranks = {}
    for i = 1, 7 do ranks[#ranks + 1] = { id = tostring(i), text = (br.RANK_TITLES and br.RANK_TITLES[i]) or tostring(i) } end
    add({ id = "t_minRank", cat = "MILITARY", label = "Lowest rank tracked", kind = "choice", opts = ranks,
          get = function() local c = tc(); if not c then return nil end; return tostring(c.minRank or 1) end,
          text = function() local m = tv("minRank") or 1; return (br.RANK_TITLES and br.RANK_TITLES[m]) or tostring(m) end,
          note = "Officers below this rank are not tracked: fewer careers kept, better performance. Lieutenant = everyone.",
          set = function(v) if tc() then br.TrackSet("minRank", tonumber(v)) end end })
    add({ id = "t_ai", cat = "MILITARY", label = "AI faction officers", kind = "bool",
          note = "Careers for officers of AI factions (aces their councils may promote) and your rivals among enemy officers."
              .. " OFF also stops their captains' confidence in battle and the rivals you make among them.",
          get = function() return tv("ai") end, set = function(v) if tc() then br.TrackSet("ai", v) end end })
    add({ id = "t_aiMax", cat = "MILITARY", label = "Officers per AI faction", kind = "step", get = function() return tv("aiMax") end,
          text = function() return tostring(tv("aiMax")) end,
          note = "How many of each faction's officers are in line for promotion at a time.", step = tstep("aiMax"), canStep = tcan("aiMax") })
    add({ id = "t_rivals", cat = "MILITARY", label = "Rival officers remembered", kind = "step", get = function() return tv("rivals") end,
          text = function() return tostring(tv("rivals")) end,
          note = "Enemy officers you have met in battle; the longest unseen are forgotten first.", step = tstep("rivals"), canStep = tcan("rivals") })
    -- KEYS: our own hotkeys (SPEC-854, aic_keys.lua) - rebind by pressing the new chord. Defects 7/8: the key rows are always
    -- listed, and read UNAVAILABLE when aic_keys.lua did not run or aickeys.dll did not load (they did nothing, silently)
    for _, k in ipairs((type(br.KEYS) == "table" and br.KEYS) or KEY_ROWS) do
        local kid = k.id
        local function keysUp()
            if not (br.KeysBinding and br.KeysStatus) then return false end
            local okS, s = pcall(br.KeysStatus)
            return not (okS and type(s) == "table" and s.why ~= nil and not s.on)   -- s.why nil = not tried yet
        end
        add({ id = "k_" .. kid, cat = "KEYS", label = k.label, kind = "key", keyId = kid,
              get = function() if not keysUp() then return nil end; return br.KeysBinding(kid) or "-" end,
              text = function()
                  if br.KeysCapturing and br.KeysCapturing() == kid then return "PRESS THE KEYS..." end
                  return ((br.KeysBinding and br.KeysBinding(kid)) or "-"):gsub("%+", " + ")
              end,
              note = "Default " .. tostring(k.default):gsub("%+", " + ") .. ". Rebind: press REBIND, then the new keys together - Ctrl, Shift or Alt with a letter, digit or F-key. Works in flight, in the map and in the hub; never while you type in a channel." })
    end
    -- #887 the Code of Service Discipline: officers and councils cite it only when what is said is a matter for the law
    local lcfg = br.LAW_CFG
    if type(lcfg) == "table" and br.LawCfgSet then
        add({ id = "law_officers", cat = "MILITARY", label = "Officers cite the Code", kind = "bool",
              note = "When talk turns to the law - a charge, a court martial, desertion, mutiny, treason - your officers know the sections of the"
                  .. " Code of Service Discipline that bear on it and may cite them; a captain, marine or official of another power knows their"
                  .. " own power's law (a trader or a civilian serves under none)."
                  .. " A citation is only words: it charges no one. Read the Code in DOCTRINE > THE CODE.",
              get = function() return lcfg.officers ~= false end, set = function(v) br.LawCfgSet("officers", v) end })
        add({ id = "law_plain", cat = "MILITARY", label = "Officers know their Code when asked plainly", kind = "bool",
              note = "Ask an officer what their Code says about a pilot who deserts, or what the law says about prisoners, and they have the"
                  .. " sections before them - not only when the formal words are used. A section they cite that their Code does not have is"
                  .. " noted in the log. OFF: only the formal words bring the Code up.",
              get = function() return lcfg.plain ~= false end, set = function(v) br.LawCfgSet("plain", v) end })
        add({ id = "law_councils", cat = "POLITICAL", label = "Councils cite their law", kind = "bool",
              note = "When what a faction council weighs is a matter for its law - a spy caught inside its realm, or treason, mutiny or a"
                  .. " defector named in what happened - the council has its own code's sections before it, and how its code rules on a"
                  .. " foreign agent taken, and may cite them in its statement. Powers whose law sits in no council (pirates, the Faithful,"
                  .. " the clans) have none. A citation decides nothing by itself.",
              get = function() return lcfg.councils ~= false end, set = function(v) br.LawCfgSet("councils", v) end })
    end
    -- defect 7: always listed; defect 4: documents and amendments also govern the doctrine FACTION COUNCILS keep - said so
    for _, d in ipairs({
        { "enabled", "Doctrine documents", "Your written doctrine reaches every officer of yours (DOCTRINE > OUR DOCTRINE), and each faction"
            .. " council keeps its own for its fleets. OFF: neither - as before." },
        { "officerOwn", "Officers keep their own doctrine", "Officers use the lessons they were taught or learned in battle, beside yours." },
        -- DOCTRINE-2 phase 1 (Ken approved 2026-11-17)
        { "routing", "Doctrine by branch", "Each officer hears the command doctrine plus his own branch's - combat (offensive or defensive), supply,"
            .. " extraction, construction or reconnaissance - read from what his ship is doing. OFF: every officer hears all of it." },
        { "amend", "Amend doctrine after battles", "Doctrine is revised from battle results - yours and the faction councils'."
            .. " OFF = it changes only when you edit or teach it, and councils keep theirs as it stands." } }) do
        local key = d[1]
        add({ id = "d_" .. key, cat = "MILITARY", label = d[2], kind = "bool", note = d[3],
              get = function() local c = br.DOC_CFG; if type(c) ~= "table" or not br.DocCfgSet then return nil end; return c[key] ~= false end,
              set = function(v) if br.DocCfgSet then br.DocCfgSet(key, v) end end })
    end
    -- the settings pass (2026-10-27 audit, section 3): every other feature's knobs, on aic_tune.lua's card, and the laws
    for _, r in ipairs(TUNE_ROWS) do if hub.tuneShown(br, r) then add(hub.tuneItem(br, r)) end end
    for _, r in ipairs(LAW_ROWS) do
        add({ id = r[1], cat = r[2], group = r.group or "LAWS", label = r[3], kind = "law", note = r[4], get = function() return true end })
    end
    return out
end

-- The current build belongs on the page; the cumulative history stays in the log.
function hub.buildLabel(build)
    local label = tostring(build or "unknown")
    local head = label:match("^(.-) %+ ") or label
    return clip(head, 180)
end

-- WIPE. Destructive, so it arms on the first press and fires on the second (the classic page and the UI-24 board share it)
-- 528 BUG ERASE-1: the erase is real only when the backend can remove what is stored (AI_Influence.MemoryErase, Codex's contract).
-- Without it the button is inactive and a press does nothing - clearing the session caches alone came back on the next load.
function hub.wipeReady()
    local b = rawget(_G, "AI_Influence")
    return b ~= nil and type(b.MemoryErase) == "function"
end
function hub.wipePress()
    if not hub.wipeReady() then hub.wipeArmed = nil; return false end
    if hub.wipeArmed then
        hub.wipeArmed = nil
        local b = rawget(_G, "AI_Influence")
        if b then
            pcall(b.MemoryErase)
            b._lastCard, b._relCache, b._worldEvents, b._intelMirror = nil, nil, nil, nil
            b._initIndex, b._settled = nil, nil
        end
    else
        hub.wipeArmed = true
    end
end

local function tabSettings(frame, x, y, w, h)
    local br = rawget(_G, "AI_Influence")
    local bottom = y + h
    local st, toggles
    if br then
        pcall(function() st = br.HubStatus and br.HubStatus() end)
        if br.MdBuildFill then st = br.MdBuildFill(st) end   -- live 264: the Systems build at load
        pcall(function() toggles = br.HubToggles and br.HubToggles() end)
    end
    local items = hub.settingsItems(br, toggles)
    local count = {}
    for _, it in ipairs(items) do count[it.cat] = (count[it.cat] or 0) + 1 end
    hub.setCat = hub.setCat or "POLITICAL"
    hub.setOpen = hub.setOpen or {}

    -- the category bar (CLAUDE WHATSNEW-1 890, Ken 2026-11-26: "add it to the classic settings screen too" - WHAT'S NEW first)
    local wnOn = br and br.WhatsNewDraw ~= nil
    local off = wnOn and 1 or 0
    local ct = frame:addTable(#SET_CATS + off, { tabOrder = nextTab(), x = x, y = y, width = w, highlightMode = "off" })
    local crow = ct:addRow(true, {})
    if wnOn then
        crow[1]:createButton({ active = true, bgColor = (hub.setCat == "WHATSNEW") and TOK.sel or nil })
            :setText("WHAT'S NEW", { halign = "center", color = TOK.npc })
        crow[1].handlers.onClick = function() hub.setCat = "WHATSNEW"; hub.setArm = {}; hub.refresh() end
    end
    for i, c in ipairs(SET_CATS) do
        crow[i + off]:createButton({ active = true, bgColor = (hub.setCat == c) and TOK.sel or nil })
            :setText(c .. ((count[c] or 0) > 0 and ("  (" .. count[c] .. ")") or ""), { halign = "center" })
        crow[i + off].handlers.onClick = function() hub.setCat = c; hub.setArm = {}; hub.refresh() end
    end
    y = y + Helper.scaleY(38)
    if wnOn and hub.setCat == "WHATSNEW" then
        local okW, eW = pcall(br.WhatsNewDraw, frame, x, y, w, math.max(Helper.scaleY(60), bottom - y - Helper.scaleY(10)))
        if not okW and DebugError then DebugError("[AICHAT][HUB] WHAT'S NEW failed to draw: " .. tostring(eW)) end
        return
    end

    local t = frame:addTable(4, { tabOrder = nextTab(), x = x, y = y, width = w,
                                  maxVisibleHeight = math.max(Helper.scaleY(60), bottom - y - Helper.scaleY(10)),
                                  backgroundID = "solid", backgroundColor = TOK.panel })
    t:setColWidthPercent(1, 46)
    t:setColWidthPercent(2, 18)
    t:setColWidthPercent(3, 18)
    -- (last column left variable: reserveScrollBar needs one, #519)
    -- Ken 2026-10-27: every group folds like a setting does ("[+] ORDERS (5)"), so a tab first reads as its groups; the fold
    -- state lives for the session. hub.setFold["CAT|group"] = true when the group is OPEN.
    hub.setFold = hub.setFold or {}
    local function gkey(g) return tostring(hub.setCat) .. "|" .. tostring(g) end
    local gpresent = {}
    for _, it in ipairs(items) do
        if it.cat == hub.setCat then local g = hub.settingGroup(it); if g then gpresent[g] = (gpresent[g] or 0) + 1 end end
    end
    local hr = t:addRow(true, {})
    hr[1]:createText("SETTING", { color = TOK.label })
    hr[2]:createText("NOW", { color = TOK.label })
    if next(gpresent) then
        hr[3]:createButton({ active = true }):setText("OPEN ALL", { halign = "center" })
        hr[3].handlers.onClick = function() for g in pairs(gpresent) do hub.setFold[gkey(g)] = true end; hub.refresh() end
        hr[4]:createButton({ active = true }):setText("CLOSE ALL", { halign = "center" })
        hr[4].handlers.onClick = function() for g in pairs(gpresent) do hub.setFold[gkey(g)] = nil end; hub.setOpen = {}; hub.setArm = {}; hub.refresh() end
    end
    local function text(row, col, s, color, span)
        local c = row[col]
        if span then c:setColSpan(span) end
        c:createText(ascii(s), { color = color or TOK.label, wordwrap = true })
    end
    -- the settings pass: this tab's rows in their groups (SET_GROUPS order; a row with no group leads the tab), each group under
    -- its sub-header. A law row reads ALWAYS ON and has no control. A row whose module is not running reads UNAVAILABLE (defect 7).
    local gorder = {}
    for gi, g in ipairs(SET_GROUPS[hub.setCat] or {}) do gorder[g] = gi end
    local mine = {}
    for i, it in ipairs(items) do
        if it.cat == hub.setCat then mine[#mine + 1] = { it = it, g = hub.settingGroup(it), i = i } end
    end
    table.sort(mine, function(a, b)
        local ga, gb = gorder[a.g or ""] or 0, gorder[b.g or ""] or 0
        if ga ~= gb then return ga < gb end
        return a.i < b.i
    end)
    hub.setArm = hub.setArm or {}
    -- a destructive OFF stays armed for a few seconds only (and never across a collapsed row, another tab or a closed hub):
    -- a stale arm must never turn a later single press into the destructive one (review of the settings pass)
    local function realNow() local okT, tn = pcall(GetCurRealTime); return (okT and tonumber(tn)) or 0 end
    local function isArmed(id) local a = tonumber(hub.setArm[id]); return a ~= nil and (realNow() - a) <= SET_ARM_S end
    -- #891 X4 draws at most 170 rows in one table (widget_fullscreen config.tableRows): past it "Too many rows" aborts the frame.
    -- An opened row costs two more rows; with ECONOMIC at 53 rows (#891 + #895) every row opened came to 173. Past the budget an
    -- opened row draws closed, and pressing it then closes the others - the page always draws.
    local openLeft
    do
        local ng, sg = 0, {}
        for _, m in ipairs(mine) do if m.g and not sg[m.g] then sg[m.g] = true; ng = ng + 1 end end
        -- 556: OTHER draws up to 8 fixed rows under the list (BUILD & CONNECTION 1 + 4, MEMORY 1 + the erase row + its note); they
        -- were never counted, so 51 rows all opened came to 171 in a real save. They are part of the budget.
        local foot = (hub.setCat == "OTHER") and 11 or 0   -- + OPENROUTER-1 key header, buttons and status
        if hub.setCat == "OTHER" and st and st.save then foot = 12 end   -- GEMINI AGENT-WAYS SPEC-P2-API-2: live Save id row (L4139) prevents 171/170 overflow
        if hub.setCat == "JEV" then foot = #((rawget(_G, "AI_Influence") or {}).JEV_WHAT or {}) + 6 end   -- CLAUDE SPEC-JEV-1: the JEV panel's rows
        -- 716 SETTINGS-ROOM-1: count only the rows that draw (a folded group draws its header only; MILITARY's 151 settings
        -- left room to open 2 rows even with most groups folded). Unfolded groups past 170 rows fold in tab order, keeping
        -- the one opened last, so the page always draws.
        local function drawn()
            local n = 0
            for _, m in ipairs(mine) do if (not m.g) or hub.setFold[gkey(m.g)] == true then n = n + 1 end end
            return n
        end
        local last = hub.setFoldLast and hub.setFoldLast[hub.setCat]
        for gi = 1, #(SET_GROUPS[hub.setCat] or {}) do
            if 1 + ng + drawn() + foot <= 169 then break end
            local gk = gkey(SET_GROUPS[hub.setCat][gi])
            if gk ~= last then hub.setFold[gk] = nil end
        end
        openLeft = math.max(0, math.floor((170 - 1 - ng - drawn() - foot) / 2))
    end
    local shown, lastG = 0, false
    for _, m in ipairs(mine) do
        local it = m.it
        if m.g ~= lastG then
            lastG = m.g
            if m.g then
                local gopen = hub.setFold[gkey(m.g)] == true
                local gr = t:addRow(true, { bgColor = TOK.btn })
                gr[1]:setColSpan(4):createButton({ active = true, bgColor = TOK.btn })
                    :setText((gopen and "[-]  " or "[+]  ") .. ascii(m.g) .. "   (" .. tostring(gpresent[m.g] or 0) .. ")",
                             { halign = "left", color = TOK.accent })
                gr[1].handlers.onClick = function()
                    hub.setFold[gkey(m.g)] = (not gopen) or nil
                    if not gopen then hub.setFoldLast = hub.setFoldLast or {}; hub.setFoldLast[hub.setCat] = gkey(m.g) end   -- 716
                    if gopen then for _, x in ipairs(mine) do if x.g == m.g then hub.setOpen[x.it.id] = nil; hub.setArm[x.it.id] = nil end end end
                    hub.refresh()
                end
            end
        end
        if (not m.g) or hub.setFold[gkey(m.g)] == true then   -- a folded group draws its header only
            shown = shown + 1
            local open = hub.setOpen[it.id] == true and openLeft > 0
            if open then openLeft = openLeft - 1 end
            local unavailable = false
            if it.get then local okG, gv = pcall(it.get); unavailable = (not okG) or gv == nil end
            local val, vcol
            if unavailable then
                val, vcol = "UNAVAILABLE", TOK.dim
            elseif it.kind == "law" then
                val, vcol = "ALWAYS ON", TOK.good
            elseif it.kind == "bool" then
                local on = it.get() and true or false
                val, vcol = on and "ON" or "OFF", on and TOK.good or TOK.dim
            else
                -- one row whose text fails reads UNAVAILABLE; it never takes the whole tab down
                local okT, tv = pcall(it.text)
                if okT and tv ~= nil then val, vcol = tv, TOK.value else val, vcol, unavailable = "UNAVAILABLE", TOK.dim, true end
            end
            local r = t:addRow(true, {})
            r[1]:createButton({ active = true, bgColor = open and TOK.sel or nil })
                :setText(ascii(it.label), { halign = "left", color = TOK.value })
                :setText2(open and "v" or ">", { halign = "right", color = TOK.dim })
            r[1].handlers.onClick = function() if (not open) and hub.setOpen[it.id] then hub.setOpen = {} end; hub.setOpen[it.id] = not open; hub.setArm[it.id] = nil; hub.refresh() end
            -- #886/#887 (Personnel Core v2 11, EC22): a row that depends on another setting draws dimmed with the reason, no controls
            local inactive = nil
            if not unavailable and it.inactive then local okI, why = pcall(it.inactive); if okI and why then inactive = tostring(why); vcol = TOK.dim end end
            text(r, 2, val, vcol, 3)
            if open then
                local dr = t:addRow(true, {})
                text(dr, 1, "     " .. it.note, TOK.label, 4)
                local cr = t:addRow(true, {})
                if unavailable then
                    text(cr, 1, "     This part of AiLive is not running - it may still be loading. If it stays like this, see AiLive > DEBUG > SYSTEMS HEALTH.", TOK.dim, 4)
                elseif inactive then
                    text(cr, 1, "     " .. inactive, TOK.dim, 4)
                elseif it.kind == "law" then
                    text(cr, 1, "     One of AiLive's laws: it is always in force and cannot be switched off.", TOK.dim, 4)
                elseif it.kind == "bool" then
                    local on = it.get() and true or false
                    local armed = it.confirmOff and isArmed(it.id)
                    cr[1]:createText("Set it to", { color = TOK.accent, halign = "right" })
                    cr[2]:createButton({ active = true, bgColor = on and TOK.sel or nil }):setText("ON", { halign = "center" })
                    cr[2].handlers.onClick = function() hub.setArm[it.id] = nil; if not on then pcall(it.set, true) end; hub.refresh() end
                    cr[3]:createButton({ active = true, bgColor = ((not on) and TOK.sel) or (armed and TOK.bad) or nil })
                        :setText(armed and it.confirmOff or "OFF", { halign = "center" })
                    -- a destructive OFF (galactic politics releases every vassal) arms on the first press and acts on the second
                    cr[3].handlers.onClick = function()
                        if on and it.confirmOff and not isArmed(it.id) then hub.setArm[it.id] = realNow(); hub.refresh(); return end
                        hub.setArm[it.id] = nil
                        if on then pcall(it.set, false) end; hub.refresh()
                    end
                elseif it.kind == "step" then
                    cr[1]:createText("Change it", { color = TOK.accent, halign = "right" })
                    -- at its end a direction is dimmed (a press there did nothing, silently); rows with no known limits stay pressable
                    local function can(d) if not it.canStep then return true end; local okC, c = pcall(it.canStep, d); return (not okC) or c == true end
                    cr[2]:createButton({ active = can(-1) }):setText("- LESS", { halign = "center" })
                    cr[2].handlers.onClick = function() pcall(it.step, -1); hub.refresh() end
                    cr[3]:createButton({ active = can(1) }):setText("+ MORE", { halign = "center" })
                    cr[3].handlers.onClick = function() pcall(it.step, 1); hub.refresh() end
                elseif it.kind == "key" then
                    local capturing = br.KeysCapturing and br.KeysCapturing() == it.keyId
                    cr[1]:createText(ascii(hub.keysNote and hub.keysNote[it.keyId] or (capturing and "Press the new keys now" or "Change it")),
                        { color = TOK.accent, halign = "right", wordwrap = true })
                    if capturing then
                        cr[2]:setColSpan(2):createButton({ active = true }):setText("CANCEL", { halign = "center" })
                        cr[2].handlers.onClick = function() pcall(br.KeysCaptureCancel); hub.refresh() end
                    else
                        cr[2]:createButton({ active = br.KeysCaptureStart ~= nil }):setText("REBIND", { halign = "center" })
                        cr[2].handlers.onClick = function()
                            hub.keysNote = hub.keysNote or {}
                            hub.keysNote[it.keyId] = nil
                            pcall(br.KeysCaptureStart, it.keyId, function(text, why)
                                hub.keysNote = hub.keysNote or {}
                                hub.keysNote[it.keyId] = text and ("Set to " .. text:gsub("%+", " + ")) or ("Not set: " .. tostring(why))
                                hub.refresh()
                            end)
                            hub.refresh()
                        end
                        cr[3]:createButton({ active = true }):setText("DEFAULT", { halign = "center" })
                        cr[3].handlers.onClick = function()
                            local ok, why = br.KeysReset(it.keyId)
                            hub.keysNote = hub.keysNote or {}
                            hub.keysNote[it.keyId] = ok and "Back to the default" or ("Not set: " .. tostring(why))
                            hub.refresh()
                        end
                    end
                elseif it.kind == "text" then
                    -- CLAUDE LOCAL-ADDR-1: type it, press Enter; a value the row does not take is said, and the old one kept
                    -- RU: the value is the box's real text (not only a placeholder), so focusing it no longer wipes the
                    -- setting; a DEFAULT button beside it puts the row's own default back (the language prompt, an address)
                    hub.textNote = hub.textNote or {}
                    cr[1]:createText(ascii(hub.textNote[it.id] or "Type it"), { color = TOK.accent, halign = "right", wordwrap = true })
                    local curv = tostring(it.get() or "")
                    local eb = cr[2]:setColSpan(2):createEditBox({ height = Helper.standardButtonHeight, defaultText = "Type it" })
                    if curv ~= "" then eb:setText(ascii(curv), {}) end
                    cr[2].handlers.onEditBoxDeactivated = function(_, typed, _, confirmed)
                        if typed == nil or typed == curv then return end
                        local okS, took = pcall(it.set, typed)
                        hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                        hub.refresh()
                    end
                    cr[4]:createButton({ active = true }):setText("DEFAULT", { halign = "center" })
                    cr[4].handlers.onClick = function()
                        local okS, took = pcall(it.reset)
                        hub.textNote[it.id] = (okS and took) and "Set" or "Not taken - kept the old one"
                        hub.refresh()
                    end
                elseif it.kind == "choice" then
                    cr[1]:createText("Choose", { color = TOK.accent, halign = "right" })
                    local opts = {}
                    for _, o in ipairs(it.opts) do opts[#opts + 1] = { id = o.id, text = ascii(o.text), icon = "", displayremoveoption = false } end
                    cr[2]:setColSpan(2):createDropDown(opts, { height = Helper.standardButtonHeight, startOption = it.get() })
                    cr[2].handlers.onDropDownConfirmed = function(_, id) if id then pcall(it.set, id) end; hub.refresh() end
                end
                if it.follow and not unavailable then
                    local fr=t:addRow(true,{})
                    fr[1]:createText("Follow this profile",{color=TOK.accent,halign="right"})
                    fr[2]:setColSpan(2):createButton({active=true,bgColor=isArmed(it.id) and TOK.bad or nil})
                        :setText(isArmed(it.id) and "PRESS AGAIN TO CLEAR YOUR CHOICES" or "FOLLOW",{halign="center"})
                    fr[2].handlers.onClick=function()
                        if not isArmed(it.id) then hub.setArm[it.id]=realNow();hub.refresh();return end
                        hub.setArm[it.id]=nil;pcall(it.follow);hub.refresh()
                    end
                end
            end
        end
    end
    if hub.setCat == "JEV" then   -- CLAUDE SPEC-JEV-1 (#202): what Jev is, its own key, what it did this session
        local JB = rawget(_G, "AI_Influence") or {}
        local wh = t:addRow(true, { bgColor = TOK.btn })
        text(wh, 1, "WHAT JEV IS", TOK.accent, 4)
        for _, ln in ipairs(JB.JEV_WHAT or {}) do local r = t:addRow(true, {}); text(r, 1, ln, TOK.dim, 4) end
        local jh = t:addRow(true, { bgColor = TOK.btn })
        text(jh, 1, "JEV KEY", TOK.accent, 4)
        local jr = t:addRow(true, {})
        jr[1]:createButton({ active = JB.JevKeyFromClipboard ~= nil }):setText("SAVE JEV KEY FROM CLIPBOARD", { halign = "center" })
        jr[1].handlers.onClick = function()
            local okK, _, msg = pcall(JB.JevKeyFromClipboard)
            hub.jevKeyMsg = okK and tostring(msg) or "The key could not be saved."
            hub.refresh()
        end
        jr[2]:createButton({ active = JB.JevKeyForget ~= nil }):setText("FORGET JEV KEY", { halign = "center" })
        jr[2].handlers.onClick = function() local ok, m = pcall(JB.JevKeyForgetText); hub.jevKeyMsg = ok and m or "The key was NOT forgotten."; hub.refresh() end
        local js = t:addRow(true, {})
        local okS, haveKey, keyLine = false, false, ""
        if JB.JevKeyStatus then okS, haveKey, keyLine = pcall(JB.JevKeyStatus) end
        text(js, 1, (hub.jevKeyMsg and (hub.jevKeyMsg .. " ") or "") .. (okS and tostring(keyLine) or "Key status unavailable."),
             (okS and haveKey) and TOK.good or TOK.dim, 4)
        local jn = t:addRow(true, {})
        text(jn, 1, (JB.JevSessionLine and JB.JevSessionLine()) or "", TOK.dim, 4)
    end
    if hub.setCat == "OTHER" then
        -- what build is running, and the erase (read-only facts and a destructive action - not settings)
        local function kv(label, value, col)
            local r = t:addRow(true, {})
            text(r, 1, label, TOK.label)
            text(r, 2, value, col or TOK.value, 3)
        end
        local sr = t:addRow(true, { bgColor = TOK.btn })
        text(sr, 1, "BUILD & CONNECTION", TOK.accent, 4)
        if st then
            kv("Interface build", hub.buildLabel(st.lua))
            -- md is nil until a conversation has been opened: MD stamps it onto the context
            kv("Systems build", st.md or "not reported yet - open a channel once", st.md and TOK.value or TOK.dim)
            kv("Model backend", (br and br.P2BackendSummary and br.P2BackendSummary(st)) or ((st.provider or "?") .. (st.model and ("  /  " .. st.model) or "")))
            if st.save then kv("Save id", st.save, TOK.dim) end
        else
            kv("Status", "unavailable - the mod interface did not finish loading; reload the UI", TOK.bad)
        end
        -- CLAUDE OPENROUTER-1: the key goes from the clipboard straight into Windows' own encryption (core.dll): it is never typed,
        -- shown, saved in the game or written to a log; only its last four characters are ever displayed
        local kh = t:addRow(true, { bgColor = TOK.btn })
        text(kh, 1, "OPENROUTER KEY", TOK.accent, 4)
        local OB = rawget(_G, "AI_Influence") or {}
        local kr = t:addRow(true, {})
        kr[1]:createButton({ active = OB.OpenRouterKeyFromClipboard ~= nil }):setText("SAVE KEY FROM CLIPBOARD", { halign = "center" })
        kr[1].handlers.onClick = function()
            local okK, _, msg = pcall(OB.OpenRouterKeyFromClipboard)
            hub.orKeyMsg = okK and tostring(msg) or "The key could not be saved."
            hub.refresh()
        end
        kr[2]:createButton({ active = OB.OpenRouterKeyForget ~= nil }):setText("FORGET KEY", { halign = "center" })
        kr[2].handlers.onClick = function() local ok, m = pcall(OB.OpenRouterKeyForgetText); hub.orKeyMsg = ok and m or "The key was NOT forgotten."; hub.refresh() end
        local kn = t:addRow(true, {})
        local okS, haveKey, keyLine = false, false, ""
        if OB.OpenRouterKeyStatus then okS, haveKey, keyLine = pcall(OB.OpenRouterKeyStatus) end
        text(kn, 1, (hub.orKeyMsg and (hub.orKeyMsg .. " ") or "") .. (okS and tostring(keyLine) or "Key status unavailable."),
             (okS and haveKey) and TOK.good or TOK.dim, 4)
        -- CLAUDE SPEC-JEV-1 (#202): the same key serves Jev, whichever service runs the conversation
        local kj = t:addRow(true, {})
        text(kj, 1, "JEV (its own tab) uses this key too unless you save one for it there - even while Player2 or your own server runs"
            .. " your conversations.", TOK.dim, 4)
        local er = t:addRow(true, { bgColor = TOK.btn })
        text(er, 1, "MEMORY", TOK.accent, 4)
        -- WIPE. Destructive, so it arms on the first press and fires on the second.
        local wr = t:addRow(true, {})
        wr[1]:createButton({ active = hub.wipeReady(), bgColor = hub.wipeArmed and TOK.bad or nil })   -- 528 ERASE-1
            :setText(hub.wipeArmed and "PRESS AGAIN TO ERASE" or "ERASE WHAT THEY REMEMBER", { halign = "center" })
        wr[1].handlers.onClick = function() hub.wipePress(); hub.refresh() end
        if hub.wipeArmed then
            wr[2]:createButton({ active = true }):setText("KEEP IT", { halign = "center" })
            wr[2].handlers.onClick = function() hub.wipeArmed = nil; hub.refresh() end
        end
        local nr = t:addRow(true, {})
        text(nr, 1, "Erasing clears what every correspondent remembers about you, and the reports you have gathered. Your ships, your credits and your standings are untouched.", TOK.dim, 4)
    elseif shown == 0 and not next(gpresent) then   -- folded groups are not "nothing"
        local er = t:addRow(true, {})
        text(er, 1, "Nothing to set here yet.", TOK.dim, 4)
    end
    -- #848 a press redraws the page: keep the player's place in this tab's list (MILITARY alone is ~50 rows closed)
    if hub.keepScroll then hub.keepScroll("settings|" .. tostring(hub.setCat), t) end
end

-- ============================================================================================
-- SHELL
-- ============================================================================================

-- #901 NEWS is the newspaper (aic_press_ui.lua registers hub.extraTabs.PRESS) unless SETTINGS turns it off; the old list is kept
-- whole as the paper's ARCHIVE view (hub.newsWire), and is what NEWS draws when the paper did not load
hub.newsWire = tabNews
local function tabNewsPaper(frame, x, y, w, h)
    local paper = hub.extraTabs and hub.extraTabs.PRESS
    local P = (rawget(_G, "AI_Influence") or {}).PRESS
    if paper and not (type(P) == "table" and P.paper == false) then return paper(frame, x, y, w, h) end
    return tabNews(frame, x, y, w, h)
end

-- UI-17 FLEET is the operations-room board (aic_fleet_boardui.lua registers hub.extraTabs.FLEETBOARD) unless SETTINGS picks
-- CLASSIC; the folding sections stay whole as hub.fleetClassic, and are what FLEET draws when the board did not load
hub.fleetClassic = tabFleet
local function tabFleetBoard(frame, x, y, w, h)
    local board = hub.extraTabs and hub.extraTabs.FLEETBOARD
    local F = (rawget(_G, "AI_Influence") or {}).FLEETB
    if board and not (type(F) == "table" and tonumber(F.look) == 2) then return board(frame, x, y, w, h) end
    return tabFleet(frame, x, y, w, h)
end
-- UI-19 INFLUENCE is the councils board (aic_influence_boardui.lua registers hub.extraTabs.INFLUENCEBOARD) unless SETTINGS picks
-- CLASSIC; the three folding columns stay whole, and are what INFLUENCE draws when the board did not load
-- UI-20 DOSSIER is the realms board (aic_dossier_boardui.lua registers hub.extraTabs.DOSSIERBOARD) unless SETTINGS picks CLASSIC
local function tabDossierBoard(frame, x, y, w, h)
    local board = hub.extraTabs and hub.extraTabs.DOSSIERBOARD
    local D = (rawget(_G, "AI_Influence") or {}).DOSB
    if board and not (type(D) == "table" and tonumber(D.look) == 2) then return board(frame, x, y, w, h) end
    return tabDossier(frame, x, y, w, h)
end
local function tabInfluenceBoard(frame, x, y, w, h)
    local board = hub.extraTabs and hub.extraTabs.INFLUENCEBOARD
    local I = (rawget(_G, "AI_Influence") or {}).INFB
    if board and not (type(I) == "table" and tonumber(I.look) == 2) then return board(frame, x, y, w, h) end
    return tabInfluence(frame, x, y, w, h)
end

local function tabIntelBoard(frame, x, y, w, h)
    local board = hub.extraTabs and hub.extraTabs.INTELBOARD
    local N = (rawget(_G, "AI_Influence") or {}).INTB
    if board and not (type(N) == "table" and tonumber(N.look) == 2) then return board(frame, x, y, w, h) end
    return tabIntel(frame, x, y, w, h)
end

-- UI-23 the POWER board (aic_power_boardui.lua); CLASSIC is aic_power.lua's own tab
local function tabPowerBoard(frame, x, y, w, h)
    local board = hub.extraTabs and hub.extraTabs.POWERBOARD
    local P = (rawget(_G, "AI_Influence") or {}).PWRB
    if board and not (type(P) == "table" and tonumber(P.look) == 2) then return board(frame, x, y, w, h) end
    local classic = hub.extraTabs and hub.extraTabs.POWER
    if classic then return classic(frame, x, y, w, h) end
    return tabDossier(frame, x, y, w, h)
end

-- UI-24 the SETTINGS board (aic_settings_boardui.lua); CLASSIC is tabSettings. The switch that turns the board off lives on this
-- same page, so a board that fails to draw is not drawn again this session: the classic page takes over at once
local function tabSettingsBoard(frame, x, y, w, h)
    local board = hub.extraTabs and hub.extraTabs.SETTINGSBOARD
    local S = (rawget(_G, "AI_Influence") or {}).SETB
    if board and not hub.setBoardFailed and not (type(S) == "table" and tonumber(S.look) == 2) then
        local ok, e = pcall(board, frame, x, y, w, h)
        if ok then return end
        hub.setBoardFailed = tostring(e)
        if DebugError then DebugError("[AICHAT][HUB] SETTINGS board FAILED, the classic page from now on: " .. tostring(e)) end
    end
    return tabSettings(frame, x, y, w, h)
end

local TAB_FN = {
    DOSSIER = tabDossierBoard, POWER = tabPowerBoard, INFLUENCE = tabInfluenceBoard, INTEL = tabIntelBoard,
    NEWS = tabNewsPaper, FLEET = tabFleetBoard, DOCTRINE = tabDoctrine, SETTINGS = tabSettingsBoard,
}

-- #673 the kit other files use to draw a tab with the same tokens and widgets (aic_corps_ui.lua)
hub.extraTabs = hub.extraTabs or {}
hub.kit = { TOK = TOK, font = font, rowH = rowH, ascii = ascii, clip = clip, nextTab = nextTab, note = note,
            sectionHeader = sectionHeader, kvRow = kvRow, textLines = textLines }

-- #848 (GH #66) A REDRAW KEEPS THE PLAYER'S PLACE. Every refresh rebuilds the frame and a rebuilt table opens at its top:
-- Ken scrolled down a dossier, opened a medal's citation, and was thrown back to the top (the dossier's 10 s card re-read
-- did the same unasked). A panel that registers a table here - AFTER its rows are added, under a key that names what it
-- shows - gets its top row and selected row back on the next redraw (vanilla menu_diplomacy: GetTopRow(t.id) before,
-- setTopRow / setSelectedRow after). A key not drawn again is forgotten, so a new officer or tab opens at its top.
hub._kept, hub._scroll = {}, {}
function hub.keepScroll(key, t)
    if not (key and t) then return end
    local s = hub._scroll[key]
    if s then
        if (tonumber(s.top) or 0) > 1 then pcall(function() t:setTopRow(s.top) end) end
        if (tonumber(s.sel) or 0) > 0 then pcall(function() t:setSelectedRow(s.sel) end) end
    end
    hub._kept[key] = t
end
local function captureScroll()
    local s = {}
    for key, t in pairs(hub._kept or {}) do
        if type(t) == "table" and t.id then
            local okT, top = pcall(GetTopRow, t.id)
            local sel = Helper and Helper.currentTableRow and Helper.currentTableRow[t.id]
            if okT and tonumber(top) then s[key] = { top = tonumber(top), sel = tonumber(sel) } end
        end
    end
    hub._scroll, hub._kept = s, {}
end

function hub.display()
    refreshHelper()
    if not Helper then log("display ABORT: Helper nil"); return end
    if hub.frame then captureScroll(); Helper.clearDataForRefresh(hub, hub.layer) end
    hub._tab = 0

    local vw = Helper.viewWidth or 1920
    local vh = Helper.viewHeight or 1080
    -- Design insets the frame 36px at 2560x1440. Expressed as a FRACTION of the viewport so a
    -- 1080p window, an ultrawide and a 4K screen all get the same proportions - a hardcoded
    -- pixel here is a 1080p bug (SPEC-420 s6).
    local mx = math.floor(vw * (36 / 2560))
    local my = math.floor(vh * (36 / 1440))

    hub.frame = Helper.createFrameHandle(hub, { x = 0, y = 0, width = vw, height = vh,
                                                layer = hub.layer, standardButtons = {},
                                                blurBackground = true })
    local frame = hub.frame
    local x, w = mx, vw - mx * 2
    -- #673 Ken: "this view needs a black background so that the brightness of the game doesn't bleed into the UI".
    -- A backdrop TABLE does not paint (live, #673c); vanilla gives a frame its background with setBackground (menu_map,
    -- menu_encyclopedia: setBackground("solid", { color = Color["frame_background_black"] })).
    local _C = rawget(_G, "Color")
    pcall(function() frame:setBackground("solid", { color = (_C and _C["frame_background_black"]) or { r = 0, g = 0, b = 0, a = 95 } }) end)

    -- UI-16 the hub frame (approved canvas, Shell board): who and where, THINKING against the allowance, the service - each read
    -- from its owner by aic_hubframe.lua. Still ONE table: a hub tab can sit at the engine's 21-table limit (live, 18537).
    -- SETTINGS > OTHER > INTERFACE "Hub status bar" OFF returns nil here and the old title row is drawn.
    local _hfA = rawget(_G, "AI_Influence")
    local bar = _hfA and _hfA.HubBarRead and _hfA.HubBarRead()
    -- CLAUDE SIMPLE-UI-1 887 (Ken, comparing the screens with the design): SIMPLIFIED's bar says who, what you have and where -
    -- no THINKING meter, cost or service figures (those stay on CLASSIC's bar and in SETTINGS)
    -- CLAUDE 888 THE COMMAND PLATE (Ken 2026-11-26 chose option A: "any text up there looks like it was just stapled on top"): one
    -- band the height of a billet (SY 44), every part a plate - a small grey label over its value, the stacked text of the CORPS
    -- billets (aic_corps_boardui.lua: label y = H/4, value y = -SY(6)) - AILIVE in a tab-blue block, CLOSE a full-height button.
    -- Still ONE table. SIMPLIFIED: who, credits, sector. CLASSIC adds the date over the sector, THINKING and the service.
    local plateH = 0
    if bar then
        local H = Helper.scaleY(44)
        local BAND = { r = 8, g = 24, b = 42, a = 100 }
        local BARCOL = { ok = TOK.good, warn = TOK.npc, bad = TOK.bad, muted = TOK.dim, value = TOK.value }
        local simpleBar = _hfA.SimpleUIOn and _hfA.SimpleUIOn()
        local function plate(cell, label, value, vcol, tip)
            cell:createButton({ active = true, scaling = false, height = H, bgColor = BAND, highlightColor = BAND, borderColor = BAND, mouseOverText = tip })
                :setText(ascii(label), { halign = "left", x = Helper.scaleX(12), y = math.floor(H / 4), color = TOK.label, fontsize = font(9) })   -- 889/890 (live 888/889: too small beside the boards)
                :setText2(ascii(value), { halign = "left", x = Helper.scaleX(12), y = -Helper.scaleY(6), color = vcol or TOK.value, fontsize = font(12) })
        end
        local function block(cell, label, bg, hl)
            local b = cell:createButton({ active = true, scaling = false, height = H, bgColor = bg, highlightColor = hl or bg, borderColor = bg })
            b:setText(label, { halign = "center", color = TOK.value, fontsize = font(label == "AILIVE" and 14 or 10) })   -- 889 (live 888: sat high): the button centres it
            return b
        end
        local parts = {}
        if bar.name then parts[#parts + 1] = { "COMMANDER", bar.name } end
        if bar.money then parts[#parts + 1] = { "CREDITS", bar.money } end
        if simpleBar then
            if bar.sector then parts[#parts + 1] = { "SECTOR", bar.sector } end
        else
            if bar.sector or bar.date then parts[#parts + 1] = { bar.date or "SECTOR", bar.sector or "" } end
            local th, sv = bar.think or {}, bar.service or {}
            local tip = "The galaxy's own thinking charged or reserved in this credited real hour, against the allowance in SETTINGS > OTHER > THINKING."
                .. " Your own conversations are counted apart."
            local lab = "THINKING"
            if th.frac then lab = lab .. "  " .. math.floor(th.frac * 100 + 0.5) .. "%" end   -- the meter, as a figure in its label
            if bar.cost then   -- QOL-COST-1: what the hour cost rides on the THINKING label; its tip says how it was counted
                lab = lab .. "  " .. tostring(bar.cost.text)
                tip = tip .. " Cost: " .. tostring(bar.cost.text) .. ". " .. tostring(bar.cost.tip or "")
            end
            parts[#parts + 1] = { lab, tostring(th.text or ""), BARCOL[th.col] or TOK.value, tip }
            parts[#parts + 1] = { "SERVICE", tostring(sv.text or ""), BARCOL[sv.col] or TOK.dim }
        end
        -- widths: AILIVE, each plate (the place and THINKING get more room), CLOSE takes what is left (reserveScrollBar, #519)
        local cols = #parts + 2
        local tt = frame:addTable(cols, { tabOrder = nextTab(), x = x, y = my, width = w, highlightMode = "off" })
        local WIDE = { SECTOR = true }
        local pctW = { 9 }
        local left = 100 - 9 - 9
        local weight, wsum = {}, 0
        for i, p in ipairs(parts) do
            local wide = WIDE[p[1]] or p[1] == bar.date or tostring(p[1]):find("^THINKING")
            weight[i] = wide and 1.5 or 1
            wsum = wsum + weight[i]
        end
        for i = 1, #parts do pctW[#pctW + 1] = math.floor(left * weight[i] / wsum) end
        for i, p in ipairs(pctW) do tt:setColWidthPercent(i, p) end
        local r = tt:addRow(true, {})
        block(r[1], "AILIVE", TOK.btn)
        for i, p in ipairs(parts) do plate(r[i + 1], p[1], p[2], p[3], p[4]) end
        block(r[cols], "CLOSE", TOK.btn, TOK.sel)
        r[cols].handlers.onClick = function() hub.close() end
        plateH = H
        -- (the old CLASSIC bar: AiLive, name, credits, date - sector, THINKING, meter, its figure, service; live 164 and QOL-COST-1
        -- 791/792 set its widths - the plates keep those lessons: the place and THINKING are the wide plates, the cost rides a label)
    else
    -- Title row: menu title left, CLOSE right.
    local tt = frame:addTable(2, { tabOrder = nextTab(), x = x, y = my, width = w,
                                   highlightMode = "off" })
    tt:setColWidthPercent(1, 84)
    -- (last column left variable: reserveScrollBar needs one, #519)
    local r = tt:addRow(true, {})
    r[1]:createText("AiLive", { color = TOK.heading, fontsize = font(18) })
    r[2]:createButton({ active = true }):setText("CLOSE", { halign = "center" })
    r[2].handlers.onClick = function() hub.close() end
    end
    local y = my + math.max(rowH(1), plateH) + Helper.scaleY((plateH > 0) and 6 or 16)   -- 888: the tabs sit just under the plate

    -- Tab strip: equal cells, the active one filled. Buttons fill their cell (chrome rule:
    -- "no pill shapes, no outlines-only").
    -- GB1 (Government UI spec 3.2 TAB_NEEDS): a tab whose board needs a getter is listed only while both exist, so before the
    -- getter ships the strip is exactly as it was (and an unlisted tab never falls back to DOSSIER)
    -- SIMPLE-UI-1 P1 (Ken 2026-11-25): SETTINGS > OTHER > INTERFACE SIMPLIFIED draws its own row - TODAY, PEOPLE, REALMS, FLEET, SETTINGS
    -- (aic_simple_ui.lua). PEOPLE and REALMS open the Classic CORPS and DOSSIER boards (route) until their own screens land, so every
    -- watcher keyed on those tabs still runs. CLASSIC: the strip exactly as before.
    local _sA = rawget(_G, "AI_Influence")
    local simple = _sA and _sA.SimpleUIOn and _sA.SimpleUIOn() and hub.extraTabs and hub.extraTabs.TODAY ~= nil and _sA.SIMPLE_TABS
    local route = simple and (_sA.SIMPLE_ROUTE or {}) or {}
    local also = simple and (_sA.SIMPLE_ALSO or {}) or {}   -- CLAUDE SIMPLE-UI-1 P3: a Classic board a Simplified screen opens (REALMS -> DOSSIER)
    local tabList = simple and _sA.SIMPLE_TABS or TABS
    if simple then
        local here = false
        for _, n in ipairs(tabList) do if hub.tab == n or route[n] == hub.tab or also[hub.tab] == n then here = true end end
        local classicOnly = false
        for _, n in ipairs(TABS) do if hub.tab == n then classicOnly = true end end
        if not here and classicOnly then hub.tab = "TODAY" end
    elseif hub.tab == "TODAY" or hub.tab == "PEOPLE" or hub.tab == "REALMS" or hub.tab == "SIMPLESET" or hub.tab == "SIMPLEFLEET" then
        hub.tab = "DOSSIER"
    end
    local shownTabs = {}
    for _, name in ipairs(TABS) do if hub.tabShown(name) then shownTabs[#shownTabs + 1] = name end end
    if simple then shownTabs = {}; for _, name in ipairs(tabList) do if hub.tabShown(name) then shownTabs[#shownTabs + 1] = name end end end
    if not hub.tabShown(hub.tab) then hub.tab = simple and "TODAY" or "DOSSIER" end
    local st = frame:addTable(#shownTabs, { tabOrder = nextTab(), x = x, y = y, width = w })
    for i = 1, #shownTabs - 1 do st:setColWidthPercent(i, math.floor(100 / #shownTabs)) end
    local sr = st:addRow(true, {})
    -- #869 Ken: each tab carries its own icon, X4-style (direction A, tools/gen_ailive_icons.py; aic_tab_* in libraries/icons.xml),
    -- the icon left of the label as in the ribbons (#846). A new icon id shows only after a full game restart.
    -- UNSCALED, as the ribbons pass them: a cell scales its own sizes, so scaleY here would scale twice (review of #869)
    local tbh = tonumber(Helper.standardButtonHeight) or 33
    local tih = math.floor(tbh * 0.72)
    local tiy = math.floor((tbh - tih) / 2)
    -- UI-16 slice 2: a tab's badge is a real count of what waits there (aic_hubframe.lua HubBadgesRead), or nothing
    local _hbA = rawget(_G, "AI_Influence")
    local okB, badges = pcall(function() return _hbA and _hbA.HubBadgesRead and _hbA.HubBadgesRead() end)
    badges = (okB and type(badges) == "table") and badges or {}
    if simple and _sA.SimpleTodayBadge then local okT, tb = pcall(_sA.SimpleTodayBadge); if okT and tb then badges.TODAY = tb end end
    for i, name in ipairs(shownTabs) do
        local on = (hub.tab == name) or (route[name] ~= nil and route[name] == hub.tab) or (also[hub.tab] == name)
        local bd = badges[route[name] or name] or badges[name] or (simple and _sA.SIMPLE_BADGE and _sA.SIMPLE_BADGE[name] and badges[_sA.SIMPLE_BADGE[name]])   -- CLAUDE 864: a Simplified tab keeps its Classic count
        -- 320 (live 2026-11-05): a new icon registers only at the next game start - the WORLD tab asked for an unknown icon on every
        -- draw (7211 'Failed to retrieve icon' lines); until then the tab is drawn as text (methods: a-new-libraries-icons-entry-...)
        local tabIcon = "aic_tab_" .. string.lower(name)
        if simple and _sA.SIMPLE_ICON and _sA.SIMPLE_ICON[name] then tabIcon = _sA.SIMPLE_ICON[name] end   -- SIMPLE-UI-1
        local hasIcon = not (_hbA and _hbA.CorpsIconValid) or _hbA.CorpsIconValid(tabIcon)
        local b = sr[i]:createButton({ active = true, bgColor = on and TOK.sel or TOK.btn, height = tbh, mouseOverText = bd and bd.why or nil })
        if hasIcon then b = b:setIcon(tabIcon, { width = tih, height = tih, x = tiy + 2, y = tiy }) end
        b = b:setText(name, { halign = "left", x = hasIcon and (tiy + 2 + tih + 6) or (tiy + 2), color = TOK.value })
        if bd then b:setText2(bd.n, { halign = "right", x = 8, color = { r = 245, g = 165, b = 36, a = 100 } }) end
        sr[i].handlers.onClick = function() hub.tab = route[name] or name; hub.refresh() end
    end
    y = y + Helper.scaleY(tonumber(Helper.standardButtonHeight) or 33) + Helper.scaleY(14)

    local bodyH = vh - y - my - Helper.scaleY(10)
    local fn = TAB_FN[hub.tab] or (hub.extraTabs and hub.extraTabs[hub.tab]) or tabDossier   -- #673 tabs other files add
    local ok, err = pcall(fn, frame, x, y, w, bodyH)
    if not ok then
        -- A tab that throws must not take the whole menu with it: draw the failure where the
        -- panel would have been. Silent breakage is the house failure mode; this is the opposite.
        log("TAB " .. tostring(hub.tab) .. " FAILED: " .. tostring(err))
        note(frame, x, y, w, "This tab failed to render: " .. tostring(err), TOK.bad)
    end

    frame:display()
    log("display DONE tab=" .. tostring(hub.tab))
end

-- #423 REFRESH IS DEFERRED, NOT IMMEDIATE, AND THIS WAS FOUND IN GAME.
-- Calling display() straight out of an onClick handler rebuilds the frame, but the engine goes
-- on presenting the OLD one: the first in-game pass had every tab switch appear ONE CLICK LATE
-- (click NEWS, still see DOSSIER; click SETTINGS, finally see NEWS). The state was always
-- correct - only the paint was stale, which is why nothing errored and no gate could see it.
-- Vanilla's idiom is a flag plus an update tick (menu_map.lua does exactly this with
-- updatePeopleInfo), so the rebuild lands on the next frame instead of inside the click.
hub.updateInterval = 0.1

function hub.onUpdate()
    -- #508 the tracker re-reads the engine every 5 s while the FLEET tab is open
    if hub.active and hub.tab == "FLEET" then
        local br = rawget(_G, "AI_Influence")
        local okT, t = pcall(function() return GetCurTime and GetCurTime() end)
        t = (okT and tonumber(t)) or 0
        if br and br.TrackerRequest and t > 0 and (t - (tonumber(br._trackerAsked) or 0)) >= 5 then pcall(br.TrackerRequest) end
        -- UI-CANVAS-11 FLEET > OPERATION redraws itself when the operation's native picture moves (aic_fleet_boardui.lua)
        local nowO = (GetCurRealTime and tonumber(GetCurRealTime())) or 0
        if br and br.OperationBoardWatch and nowO - (tonumber(hub._opWatchAt) or 0) >= 1 then
            hub._opWatchAt = nowO
            local okW, moved = pcall(br.OperationBoardWatch)
            if okW and moved then hub._refresh = true end
        end
    end
    -- live 844-847: DOSSIER asked MD for the realms' relations after a load (aic_dossier_boardui.lua); redraw once they land
    if hub.active and hub.tab == "DOSSIER" and hub._dosWaitRel then
        local br = rawget(_G, "AI_Influence")
        local nowD = (GetCurRealTime and tonumber(GetCurRealTime())) or 0
        if nowD - (tonumber(hub._dosWatchAt) or 0) >= 0.5 then
            hub._dosWatchAt = nowD
            local okF, f = pcall(function() return br and br.HubFactions and br.HubFactions() end)
            if okF and type(f) == "table" and #f > 0 then hub._dosWaitRel = nil; hub._refresh = true
            elseif nowD - (tonumber(hub._dosWaitRel) or nowD) > 10 then hub._dosWaitRel = nil end   -- no answer: stop watching
        end
    end
    -- 316 (live #1105b315): THE DIRECTORATE redraws itself when the answer to a request lands (it stayed stale until reopened)
    if hub.active and hub.tab == "INTEL" then
        local br = rawget(_G, "AI_Influence")
        local nowR = (GetCurRealTime and tonumber(GetCurRealTime())) or 0
        if br and br.DirectorateBoardWatch and nowR - (tonumber(hub._dirWatchAt) or 0) >= 1 then
            hub._dirWatchAt = nowR
            local okW, moved = pcall(br.DirectorateBoardWatch)
            if okW and moved then hub._refresh = true end
        end
    end
    -- GB1: the GOVERNMENT board looks for a change every gb_refresh seconds (WHEN OPENED = 0: never) and redraws only when the
    -- getter's fingerprint moved - an idle board draws nothing
    if hub.active and hub.tab == "GOVERNMENT" then
        local br = rawget(_G, "AI_Influence")
        local nowG = (GetCurRealTime and tonumber(GetCurRealTime())) or 0
        local everyG = (br and br.GovBoardPending and br.GovBoardPending()) and 1 or (tonumber(br and br.GOVB and br.GOVB.refresh) or 10)
        if br and br.GovBoardWatch and (tonumber(br.GOVB and br.GOVB.refresh) or 10) > 0
            and nowG - (tonumber(hub._govWatchAt) or 0) >= everyG then
            hub._govWatchAt = nowG
            local okW, moved = pcall(br.GovBoardWatch)
            if okW and moved then hub._refresh = true end
        end
    end
    -- live 678: POWER > ACCORDS redraws itself while the realms' commitments are being read (it said "not to hand" until reopened)
    if hub.active and hub.tab == "POWER" then
        local br = rawget(_G, "AI_Influence")
        local nowA = (GetCurRealTime and tonumber(GetCurRealTime())) or 0
        if br and br.AccordsBoardWatch and nowA - (tonumber(hub._accWatchAt) or 0) >= 1 then
            hub._accWatchAt = nowA
            local okW, moved = pcall(br.AccordsBoardWatch)
            if okW and moved then hub._refresh = true end
        end
    end
    if hub._refresh and hub.active then
        hub._refresh = nil
        hub.display()
    end
end

function hub.refresh()
    hub._refresh = true
end

function hub.ensureRegistered()
    refreshHelper()
    _G.Menus = _G.Menus or {}
    local found = false
    for i, m in ipairs(_G.Menus) do if m.name == hub.name then _G.Menus[i] = hub; found = true; break end end
    if not found then table.insert(_G.Menus, hub) end
    if Helper and Helper.registerMenu and not hub._registered then
        local ok = pcall(Helper.registerMenu, hub); hub._registered = ok
    end
    log("ensureRegistered registered=" .. tostring(hub._registered == true))
    return hub._registered == true
end

function hub.open(tab, overComm)
    local br=rawget(_G,"AI_Influence");if br and br.BudgetActivity then br.BudgetActivity("AiLive hub opened") end
    -- #687c over a live comm, vanilla keeps drawing the NPC portrait bottom-right (top edge ~0.63 of the screen); panels
    -- in the right column end above it (aic_corps_ui) instead of running underneath
    hub.overComm = overComm and true or nil
    local _tk = string.upper(tostring(tab or ""))
    if tab and (TAB_FN[_tk] or (hub.extraTabs and hub.extraTabs[_tk])) and hub.tabShown(_tk) then hub.tab = _tk end
    -- SETUP-1 (Ken 2026-11-05 SETUP-TRIGGER): the first opening of the hub on a save shows the setup guide, once - never over a
    -- live channel, never when SETTINGS "Setup guide" says NEVER, never before the save's card says whether it was shown
    if not overComm and br and br.SetupWanted and br.SetupWanted() and hub.extraTabs and hub.extraTabs.SETUP then
        hub.tab = "SETUP"; pcall(br.SetupMarkSeen)
    -- CLAUDE (Codex paused) 610 ONBOARD-1: the next plain opening on a save lands on GETTING STARTED, once - never when a tab was
    -- asked for, never over a live channel, never when SETTINGS "Getting started" is OFF, never before the save's card is read
    elseif not overComm and not tab and br and br.GuideWanted and br.GuideWanted() and hub.extraTabs and hub.extraTabs.GUIDE then
        hub.tab = "GUIDE"; pcall(br.GuideMarkShown)
    end
    hub._openRequested = true
    hub.ensureRegistered()
    if OpenMenu then OpenMenu(hub.name, nil, nil, true)
    elseif hub.onShowMenu then hub.onShowMenu() end
end

function hub.onShowMenu()
    refreshHelper()
    -- Same guard as aic_menu: X4 restores whatever menu was active when the player saved, and a
    -- bare load-restore must close rather than build a frame nobody asked for.
    if not hub._openRequested then
        if Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, hub) end
        hub.cleanup()
        return
    end
    hub._openRequested = false
    hub.active = true
    hub.display()
end

function hub.showMenuCallback(_, tab) if tab then hub.tab = tostring(tab) end; hub.onShowMenu() end
-- live 258/259 (2026-11-05): a call answered with F while the hub was open lost its channel. 258 closed the hub with
-- closeMenuAndReturn - its ReturnFromMenu went into the conversation just started under it (g_finish, closed 4 s later). 259 used
-- Helper.closeMenu(hub, "close"), whose allowAutoMenu reopens TopLevelMenu (helper.lua closeMenu) - that displaced the new
-- conversation at once (g_cancel). The only close that leaves a starting conversation alone is no result and no auto menu,
-- Helper.closeMenu(menu, nil, false, false) - aic_menu.lua already leaves a top-level chat that way. So: when the engine closes
-- the hub (a conversation starting over it) or the answer key closes it first ("conv"), it closes that way; Escape and the
-- CLOSE button keep the return they always had (no conversation underneath). The engine's reason is logged once per close.
function hub.onCloseElement(dueToClose)
    if DebugError then DebugError("[AICHAT][HUB] closed by the engine (" .. tostring(dueToClose) .. ")") end
    if dueToClose == "back" then hub.close() else hub.close("conv") end
end

function hub.cleanup()
    hub.active = false
    hub.frame = nil
    hub._kept, hub._scroll = {}, {}   -- #848 a closed hub opens at the top next time
    hub.setArm = {}   -- SETTINGS: a destructive OFF armed before the hub closed is not armed when it opens again
    hub.newsFilter, hub.newsOpen = "ALL", nil   -- UI-02 (#95, audit N2): a filter left on SOCIAL hid the peace rows next time
    -- #901 the paper opens on its front page next time, and what this visit showed is no longer "new"
    local pu = (rawget(_G, "AI_Influence") or {})._pressUI
    if type(pu) == "table" then pu.view, pu.open = "FRONT", nil; if pu.seenShown then pu.seen = pu.seenShown end end
end

function hub.close(why)
    hub.cleanup()
    if hub.overComm and AI_Influence.LeaveConvSurface then AI_Influence.LeaveConvSurface(hub)   -- #853d
    elseif why == "conv" and Helper and Helper.closeMenu then pcall(Helper.closeMenu, hub, nil, false, false)   -- a conversation is starting
    elseif Helper and Helper.closeMenuAndReturn then pcall(Helper.closeMenuAndReturn, hub) end
end

-- Register as soon as Helper exists; the open path calls this again idempotently.
pcall(hub.ensureRegistered)
log("aic_hub.lua loaded")
