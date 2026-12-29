-- aic_plaintext.lua - #671 TEXT THE GAME'S FONT CAN DRAW (Ken 2026-10-23: "there are some characters not rendering
-- properly in messages"; live: "Mercury Vanguard (EMA<box>604)", "Phase<box>1 screen").
--
-- The model writes typographic punctuation - the non-breaking hyphen U+2011 inside ship IDs, narrow no-break spaces,
-- curly quotes, em dashes - and X4's UI font draws each as a missing-glyph box. aic_table.lua and aic_menu.lua already
-- fold their own text; the inbox (comms_incoming, 13 senders in 9 files) did not. One wrapper on the global
-- AddUITriggeredEvent folds title, body and sender of every comms_incoming at the single point they all pass through.
-- Letters (accents etc.) are left alone: only the General Punctuation block (U+2000-U+206F), U+00A0 and U+00AD change.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(m) if DebugError then DebugError("[AICHAT][TEXT] " .. tostring(m)) end end

-- U+2000 + n -> replacement (n = the third UTF-8 byte - 128, second byte 128); unlisted punctuation is dropped
local P80 = {
    [0x10] = "-", [0x11] = "-", [0x12] = "-", [0x13] = "-", [0x14] = " - ", [0x15] = " - ",
    [0x16] = "||", [0x17] = "_", [0x18] = "'", [0x19] = "'", [0x1A] = "'", [0x1B] = "'",
    [0x1C] = '"', [0x1D] = '"', [0x1E] = '"', [0x1F] = '"', [0x20] = "+", [0x21] = "++", [0x22] = "-",
    [0x24] = ".", [0x25] = "..", [0x26] = "...", [0x27] = "-", [0x30] = "%", [0x32] = "'", [0x33] = '"',
    [0x35] = "'", [0x36] = '"', [0x39] = "<", [0x3A] = ">", [0x3C] = "!!", [0x3D] = "?!", [0x3E] = "-",
}
-- the space family U+2000-U+200A, U+2028/2029, U+202F (and U+205F in the next row) become one space
for n = 0x00, 0x0A do P80[n] = " " end
P80[0x28], P80[0x29], P80[0x2F] = " ", " ", " "
-- zero-width and direction marks become nothing
for _, n in ipairs({ 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E }) do P80[n] = "" end
local P81 = { [0x1F] = " ", [0x20] = "", [0x44] = "/", [0x47] = "??", [0x48] = "?!", [0x49] = "!?" }

-- pure: fold one string (nil-safe)
function AI_Influence.PlainText(s)
    if s == nil then return s end
    s = tostring(s)
    if not s:find("[\194\226]") then return s end
    s = s:gsub("\226\128([\128-\191])", function(c) return P80[c:byte() - 128] or "" end)
    s = s:gsub("\226\129([\128-\175])", function(c) return P81[c:byte() - 128] or "" end)
    s = s:gsub("\226\134\146", "->"):gsub("\226\134\144", "<-")   -- arrows the model likes
    s = s:gsub("\194\160", " "):gsub("\194\173", "")              -- no-break space, soft hyphen
    return (s:gsub("  +", " "))
end

-- #671b engine order ids in a message read as words (live: "idle on TradeRoutine_Advanced", "remains on Wait order").
-- Whole compound ids only (frontier match on the vanilla 9.00 order ids), so ordinary words are never touched.
local ORDER_WORDS = {
    TradeRoutine = "auto-trade", TradeRoutine_Basic = "auto-trade", TradeRoutine_Advanced = "auto-trade", TradePerform = "trade run",
    SingleTrade = "trade run", SingleBuy = "purchase run", SingleSell = "sales run", TradeExchange = "trade", Middleman = "trade",
    MiningRoutine = "auto-mine", MiningRoutine_Basic = "auto-mine", MiningRoutine_Advanced = "auto-mine", MiningRoutine_Expert = "auto-mine",
    MiningPlayer = "mining", MiningCollect = "mining", Wait = "hold", MoveWait = "hold", WaitForSignal = "hold",
    Patrol = "patrol", Police = "police patrol", Plunder = "raid", Attack = "attack", AttackInRange = "attack",
    PlayerAttack = "attack", Attack_Player = "attack", Escort = "escort", Assist = "escort", Follow = "escort",
    ProtectShip = "guard", ProtectStation = "guard", ProtectPosition = "guard", DockAndWait = "dock", DockAt = "dock",
    MoveGeneric = "move", MoveToObject = "move", Flee = "retreat", Board = "boarding", Explore = "scouting",
    Recon = "scouting", Prospect = "prospecting", Repair = "repair", Resupply = "resupply", GetSupplies = "resupply",
    Recycle = "decommission", RecycleDefault = "decommission", SalvageRoutine = "salvage", SalvageCollect = "salvage",
    Collect = "collection run", CollectLockbox = "collection run", RescueShip = "rescue", Undock = "undock",
    DepositInventory = "deposit run", RestockSubordinates = "replacement ship order", SupplyFleet = "fleet supply",
}
AI_Influence.ORDER_WORDS = ORDER_WORDS
function AI_Influence.OrderWords(s)
    if s == nil then return s end
    -- compound ids only (CamelCase or an underscore): "Police", "Wait", "Follow" are also plain words and ship names
    -- ("ARG Police Elite Vanguard"), so a single word is never replaced
    return (tostring(s):gsub("%f[%w_]([%u][%w_]*)%f[^%w_]", function(w)
        if w:find("_", 1, true) or w:find("%l%u") then return ORDER_WORDS[w] end
    end))
end

-- 643 (live 642: "Confirmed: goto sector to self: ACKNOWLEDGED", "step 1 goto_sector to self"): the mod's own name for a move, and
-- "to self" on a step the captain flies herself, in a record line or a step line - never in prose (only its callers pass those)
function AI_Influence.StepWords(s)
    if s == nil then return s end
    s = tostring(s):gsub(" to self:", ":"):gsub(" to self%s*$", "")
    return (s:gsub("%f[%w_]goto[_ ]sector%f[^%w_]", "move"))
end

-- the one point every inbox message passes through
function AI_Influence.PlainTextWrap(add)
    -- GEMINI UI-EVENT-2ARG-1 (#200): preserve 2-arg stack count (lua_gettop == 2) so 2-arg events stay 2-arg at C++ entry
    return function(screen, control, ...)
        local n = select("#", ...)
        if n == 0 or (n == 1 and select(1, ...) == nil) then
            return add(screen, control)
        end
        local param = select(1, ...)
        if screen == "ai_influence" and control == "comms_incoming" and type(param) == "table" then
            param.title = AI_Influence.PlainText(param.title)
            param.body = AI_Influence.OrderWords(AI_Influence.PlainText(param.body))
            param.sender = AI_Influence.PlainText(param.sender)
        elseif screen == "ai_influence" and control == "news_edition_write" and type(param) == "table" then
            -- 802 (Ken live 800: the GNN bulletin drew boxes for its dashes and apostrophes): the newscast's headline, body and
            -- wire parts are folded the same way before MD writes them to the Logbook
            param.nhead = AI_Influence.PlainText(param.nhead)
            param.nbody = AI_Influence.PlainText(param.nbody)
            for k, v in pairs(param) do
                if type(k) == "string" and k:find("^wire_part_") and type(v) == "string" then param[k] = AI_Influence.PlainText(v) end
            end
        end
        return add(screen, control, param, select(2, ...))
    end
end
if AddUITriggeredEvent and not AI_Influence._plainWrapped then
    AI_Influence._plainWrapped = true
    AddUITriggeredEvent = AI_Influence.PlainTextWrap(AddUITriggeredEvent)
    log("comms_incoming text folded for the UI font")
end

-- 739 (GitHub #139, nnn3323 on Nexus): Cyrillic letters (U+0400-U+04FF, two bytes led by 208-211) are drawn by X4's own font -
-- Russian is a game language - so the hub's ASCII folds keep them ("L - Барбаросса - 003" read "L -- 003"). Other multi-byte
-- characters still fold (#422: an em dash drew as a box).
-- 974 (GitHub #178, MrMikeCZE on Nexus): accented Latin letters too - X4 ships in Czech, Polish, German, French, Spanish,
-- Italian and Portuguese, so its font draws U+00C0-U+00FF (lead byte 195, except the signs x and / at C3 97 / C3 B7) and
-- Latin Extended-A/B U+0100-U+024F (lead bytes 196-201: c-caron, r-caron, z-caron, l-stroke, ...). "Siroky Prikop" read
-- "iroky P ikop" and "Bozi rise Paranid" read "Bo i i e Paranid" in the dashboard and the news pop-up.
function AI_Influence.KeepGlyph(ch)
    if type(ch) ~= "string" or #ch ~= 2 then return false end
    local b, c = ch:byte(1), ch:byte(2)
    if b >= 208 and b <= 211 then return true end                 -- Cyrillic (739, #139)
    if b == 195 then return c >= 128 and c ~= 151 and c ~= 183 end   -- Latin-1 letters, not the multiply / divide signs
    return b >= 196 and b <= 201                                 -- Latin Extended-A and -B
end
-- characters, not bytes: a two-byte letter counts once and a clip never cuts one in half
function AI_Influence.ULen(s)
    local _, n = tostring(s or ""):gsub("[^\128-\191]", "")
    return n
end
function AI_Influence.UClip(s, n)
    s = tostring(s or "")
    if AI_Influence.ULen(s) <= n then return s end
    local out, k = {}, 0
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if k >= n - 3 then break end
        k = k + 1
        out[k] = ch
    end
    return table.concat(out) .. "..."
end

log("aic_plaintext.lua loaded")
