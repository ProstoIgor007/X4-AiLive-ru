-- aic_warneed.lua - SPEC-415-F2 WAR CONTRACTS, SLICE 1: A FACTION THAT REALLY NEEDS WARSHIPS ASKS THE PLAYER (#564, GH #13).
--
-- X4 creates the strategic problem; AiLive gives it a person and a conversation. MD (ai_influence_diplomacy.xml War_need)
-- checks war, relations, current shipbuilding, fleet strength and recorded combat losses. It sends those engine facts
-- and eligible routes. A known station manager is needed only for the original yardless request to the player.
--   AIChat.war_need   -> that manager writes ONE request from the facts; it reaches the player as an incoming comm and is
--                        held for the conversation.
--   conversation turn -> talking to that manager, the request is in his prompt; the player's answer is read
--                        deterministically and remembered once.
-- NOT in this slice: transferring a ship. Ownership changes only when the player names the ship and confirms, and X4
-- confirms the new owner (scope guards in GH #13). Until then the manager may ask, bargain and remember - not receive.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][WARNEED] " .. tostring(msg)) end
end
-- #85 (GH #85): a realm's NAME as the player reads it, never its raw id; a stored name that is the id itself is no name
-- (aic_uix FacDisplay; the same rule here for a harness that loads this file alone)
local function facName(nm, fac, dflt)
    if AI_Influence.FacDisplay then return AI_Influence.FacDisplay(nm, fac, dflt) end
    nm, fac = tostring(nm or ""), tostring(fac or "")
    if nm ~= "" and nm ~= fac then return nm end
    return (fac ~= "" and ((AI_Influence.FactionName and AI_Influence.FactionName(fac)) or fac)) or dflt or ""
end

local function parse(params)
    local p = {}
    for pair in string.gmatch(tostring(params or ""), "([^|]+)") do
        local eq = string.find(pair, "=")
        if eq then p[string.sub(pair, 1, eq - 1)] = string.sub(pair, eq + 1) end
    end
    return p
end

-- ---------------------------------------------------------------- pure (warneedgate_test.py)

function AI_Influence.WarNeedFacts(p)
    local facts = facName(p.fname, p.fac, "our faction") .. " is at war with " .. facName(p.ename, p.enemy, "an enemy")
    local yards, wharfs = tonumber(p.yards), tonumber(p.wharfs)
    if (yards == 0 and wharfs == 0) or (yards == nil and wharfs == nil and (not p.basis or p.basis == "yardless")) then
        -- Older saved requests originate from the yardless-only gate.
        facts = facts .. " and has no working shipyard or wharf left - it cannot build its own warships"
    elseif yards and wharfs then
        facts = facts .. "; it has " .. yards .. " operational shipyard" .. (yards == 1 and "" or "s")
            .. " and " .. wharfs .. " operational wharf" .. (wharfs == 1 and "" or "s")
    end
    local lost = tonumber(p.loss24)
    if lost and lost > 0 then
        facts = facts .. "; at its latest fleet review it had lost " .. (lost >= 3 and "at least " or "") .. lost
            .. (lost == 1 and " warship" or " warships") .. " in the last 24 hours"
    end
    return facts .. AI_Influence.WarStrengthLine(p)
end

-- #585 GH #26 slice 2: how desperate, from the ENGINE (MD counts each side's M/L/XL warships). A plain statement of the
-- numbers and the ratio - the character judges what it means for the price.
function AI_Influence.WarStrengthLine(p)
    local own, foe = tonumber(p and p.own), tonumber(p and p.foe)
    if not own or not foe then return "" end
    local s = "; it has " .. own .. " warship" .. (own == 1 and "" or "s") .. " against " .. foe .. " of "
        .. facName(p.ename, p.enemy, "the enemy") .. "'s"
    if own == 0 then return s .. " (no warships of its own left)" end
    if foe == 0 then return s .. " (no opposing warships observed)" end
    if foe >= own * 2 then return s .. " (outnumbered about 1 to " .. math.floor(foe / own + 0.5) .. ")" end
    if own * 5 <= foe * 3 then return s .. " (outnumbered)" end
    if own >= foe * 2 then return s .. " (it outnumbers them about " .. math.floor(own / math.max(foe, 1) + 0.5) .. " to 1)" end
    return s .. " (roughly even)"
end

function AI_Influence.WarNeedPrompt(p)
    return "You are " .. tostring(p.who or "a station manager") .. ", manager of " .. tostring(p.sta or "a station")
        .. " in " .. tostring(p.sector or "your sector") .. ", speaking for " .. tostring(p.fname or "your faction")
        .. ". FACT (from the engine, not a story): " .. AI_Influence.WarNeedFacts(p) .. "."
        .. " Contact the player - an independent captain with warships of their own - and ask whether they would let your"
        .. " faction have one or more COMBAT SHIPS. 2-4 sentences in your own voice: why you need them, what you could"
        .. " offer in return. Do not promise money or terms you cannot guarantee, do not invent fleets, battles or numbers,"
        -- #564b live: "our shipyards have been shattered by the war" - the engine says only that there are none, not why
        .. " and do not explain WHY you have no shipyard - you only know that you have none."
        .. " Respond with only the message."
end

-- #586 GH #26 slice 3: the faction's LEDGER of deals with the player - engine-confirmed settlements only (a sale the
-- engine paid and transferred, a gift whose owner it read back). Every later prompt states it as fact, so a faction that
-- was gouged REMEMBERS the price against the hull's engine value; what that means for trust is the character's call.
-- Bannerlord v6.0.2: CounterpartySocialState keeps trust per counterparty and the model's own relation action moves it.
AI_Influence._warDeals = AI_Influence._warDeals or {}   -- fac -> { {kind, ids, price, value, st, cov, why}, ... }
AI_Influence._warCovenants = AI_Influence._warCovenants or {}   -- idcode -> { id, ship, seller, buyer, kind, target, label, untilT }

-- SPEC-WAR-CONTRACTS-F1 (GH #13): 24-hour engine-verified end-use covenants on transferred/sold warships.
local COV_REALMS = {
    { "holy order of the pontifex", "holyorder", "Holy Order of the Pontifex" },
    { "holy order", "holyorder", "Holy Order of the Pontifex" },
    { "alliance of the word", "alliance", "Alliance of the Word" },
    { "antigone republic", "antigone", "Antigone Republic" },
    { "argon federation", "argon", "Argon Federation" },
    { "hatikvah free league", "hatikvah", "Hatikvah Free League" },
    { "ministry of finance", "ministry", "Ministry of Finance" },
    { "teladi company", "teladi", "Teladi Company" },
    { "godrealm of the paranid", "paranid", "Godrealm of the Paranid" },
    { "realm of the trinity", "trinity", "Realm of the Trinity" },
    { "zyarth patriarchy", "split", "Zyarth Patriarchy" },
    { "free families", "freesplit", "Free Families" },
    { "fallen families", "fallensplit", "Fallen Families" },
    { "queendom of boron", "boron", "Queendom of Boron" },
    { "kingdom of boron", "boron", "Queendom of Boron" },
    { "terran protectorate", "terran", "Terran Protectorate" },
    { "segarian pioneers", "pioneers", "Segarian Pioneers" },
    { "scale plate pact", "scaleplate", "Scale Plate Pact" },
    { "duke's buccaneers", "buccaneers", "Duke's Buccaneers" },
    { "court of curbs", "court", "Court of Curbs" },
    { "vigor syndicate", "loanshark", "Vigor Syndicate" },
    { "riptide rakers", "scavenger", "Riptide Rakers" },
    { "holyorder", "holyorder", "Holy Order of the Pontifex" },
    { "antigone", "antigone", "Antigone Republic" },
    { "hatikvah", "hatikvah", "Hatikvah Free League" },
    { "ministry", "ministry", "Ministry of Finance" },
    { "freesplit", "freesplit", "Free Families" },
    { "fallensplit", "fallensplit", "Fallen Families" },
    { "zyarth", "split", "Zyarth Patriarchy" },
    { "scaleplate", "scaleplate", "Scale Plate Pact" },
    { "scale plate", "scaleplate", "Scale Plate Pact" },
    { "buccaneers", "buccaneers", "Duke's Buccaneers" },
    { "pioneers", "pioneers", "Segarian Pioneers" },
    { "segarian", "pioneers", "Segarian Pioneers" },
    { "loanshark", "loanshark", "Vigor Syndicate" },
    { "vigor", "loanshark", "Vigor Syndicate" },
    { "scavenger", "scavenger", "Riptide Rakers" },
    { "riptide", "scavenger", "Riptide Rakers" },
    { "trinity", "trinity", "Realm of the Trinity" },
    { "paranid", "paranid", "Godrealm of the Paranid" },
    { "teladi", "teladi", "Teladi Company" },
    { "terran", "terran", "Terran Protectorate" },
    { "boron", "boron", "Queendom of Boron" },
    { "argon", "argon", "Argon Federation" },
    { "split", "split", "Zyarth Patriarchy" },
    { "yaki", "yaki", "Yaki" },
    { "kaori", "kaori", "Kaori" },
}
local BAD_SEC = {
    ["war"] = true, ["peace"] = true, ["combat"] = true, ["space"] = true, ["our space"] = true, ["your space"] = true,
    ["their space"] = true, ["reserve"] = true, ["fleet"] = true, ["service"] = true, ["action"] = true, ["return"] = true,
}
local function resolveCovRealm(seg)
    local s = " " .. tostring(seg or ""):lower() .. " "
    for _, r in ipairs(COV_REALMS) do
        local pat = "%f[%w]" .. r[1]:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1") .. "%f[%W]"
        if s:find(pat) then return r[2], facName(r[3], r[2], r[3]) end
    end
    return nil, nil
end
local function cleanSecTail(raw)
    local s = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("%s+[fF][oO][rR]%s+[%d,%.]+.*$", "")
    s = s:gsub("%s+[aA][tT]%s+[%d,%.]+.*$", "")
    s = s:gsub("[%.%!%?,;:]+.*$", "")
    s = s:gsub("%s+[aA][nN][dD]%s+.*$", "")
    s = s:gsub("^the%s+", ""):gsub("^The%s+", "")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
function AI_Influence.WarConditionParse(text, knownSectors)
    local t = tostring(text or "")
    if t == "" then return nil end
    local low = t:lower()
    -- 1. Non-aggression end-use covenant: "never attack <Realm>", "never use ... against <Realm>", "not against <Realm>"
    for _, pat in ipairs({
        "never%s+attack%s+([^%.%!%?,;]+)",
        "do%s+not%s+attack%s+([^%.%!%?,;]+)",
        "don't%s+attack%s+([^%.%!%?,;]+)",
        "no%s+attacking%s+([^%.%!%?,;]+)",
        "never%s+use%s+.-%s+against%s+([^%.%!%?,;]+)",
        "do%s+not%s+use%s+.-%s+against%s+([^%.%!%?,;]+)",
        "don't%s+use%s+.-%s+against%s+([^%.%!%?,;]+)",
        "not%s+use%s+.-%s+against%s+([^%.%!%?,;]+)",
        "not%s+against%s+([^%.%!%?,;]+)",
        "never%s+turn%s+.-%s+on%s+([^%.%!%?,;]+)",
        "do%s+not%s+turn%s+.-%s+on%s+([^%.%!%?,;]+)",
        "don't%s+turn%s+.-%s+on%s+([^%.%!%?,;]+)",
    }) do
        local tail = low:match(pat)
        if tail then
            local fid, lbl = resolveCovRealm(tail)
            if fid then return { kind = "no_attack_fac", target = fid, label = lbl } end
        end
    end
    -- 2. Sector-bound end-use covenant: "stays in <Sector>", "only in <Sector>", "only to defend <Sector>", "bound to <Sector>"
    for _, pat in ipairs({
        "[sS]tays?%s+in%s+([^%.%!%?,;]+)",
        "[rR]emains?%s+in%s+([^%.%!%?,;]+)",
        "[kK]eep%s+.-%s+in%s+([^%.%!%?,;]+)",
        "[kK]ept%s+in%s+([^%.%!%?,;]+)",
        "[oO]nly%s+to%s+defend%s+([^%.%!%?,;]+)",
        "[oO]nly%s+in%s+([^%.%!%?,;]+)",
        "[bB]ound%s+to%s+([^%.%!%?,;]+)",
        "[rR]estricted%s+to%s+([^%.%!%?,;]+)",
        "[sS]tationed%s+in%s+([^%.%!%?,;]+)",
    }) do
        local raw = t:match(pat)
        if raw then
            local cand = cleanSecTail(raw)
            if cand ~= "" and not BAD_SEC[cand:lower()] then
                if type(knownSectors) == "table" then
                    local lc = cand:lower()
                    for k, v in pairs(knownSectors) do
                        local nm = (type(k) == "number") and tostring(v) or tostring(k)
                        if nm:lower() == lc then return { kind = "sector_bound", target = nm, label = nm } end
                    end
                elseif #cand >= 3 and cand:match("^[%u][%w'%-%s]*$") then
                    return { kind = "sector_bound", target = cand, label = cand }
                end
            end
        end
    end
    return nil
end
function AI_Influence.WarConditionText(cov)
    if type(cov) ~= "table" or not cov.kind or not cov.target or cov.target == "" then return "" end
    if cov.kind == "no_attack_fac" then
        return "24-hour end-use covenant: may not attack " .. facName(cov.label, cov.target, cov.target)
    elseif cov.kind == "sector_bound" then
        return "24-hour end-use covenant: bound to " .. tostring(cov.label or cov.target) .. " (2-hour transit grace)"
    end
    return ""
end

function AI_Influence.WarDealsLine(list)
    if type(list) ~= "table" or #list == 0 then return "" end
    local parts = {}
    for i = math.max(1, #list - 3), #list do
        local d = list[i]
        local ctxt = (type(d) == "table" and d.cov) and AI_Influence.WarConditionText(d.cov) or ""
        local csuf = (ctxt ~= "") and (" [" .. ctxt .. "]") or ""
        if type(d) == "table" and d.kind == "breach" then
            parts[#parts + 1] = "your faction BROKE its warship end-use covenant with the player on " .. tostring(d.ids)
                .. ((d.why and d.why ~= "") and (" (" .. tostring(d.why) .. ")") or "")
        elseif type(d) == "table" and d.kind == "gift" then
            parts[#parts + 1] = "the player GAVE your faction " .. tostring(d.ids) .. " for nothing" .. csuf
        elseif type(d) == "table" then
            local v, pr = tonumber(d.value) or 0, tonumber(d.price) or 0
            local s = "your faction BOUGHT " .. tostring(d.ids) .. " from the player for " .. math.floor(pr) .. " Cr"
            if v > 0 then
                s = s .. " (the engine valued the hulls at about " .. math.floor(v) .. " Cr - you paid "
                    .. string.format("%.1f", pr / v) .. "x their value)"
            end
            parts[#parts + 1] = s .. csuf
        end
    end
    return "Your faction's past dealings with the player (engine-confirmed): " .. table.concat(parts, "; ") .. "."
end
function AI_Influence.WarDealsFor(fac) return AI_Influence.WarDealsLine(AI_Influence._warDeals[tostring(fac)]) end
local function recordDeal(fac, d)
    fac = tostring(fac or "")
    if fac == "" then return end
    local l = AI_Influence._warDeals[fac] or {}
    l[#l + 1] = d
    while #l > 8 do table.remove(l, 1) end
    AI_Influence._warDeals[fac] = l
end
AI_Influence.WarRecordDeal = recordDeal

-- the player's answer, read from his own words: "accept" | "decline" | "negotiate" | nil
local ACCEPT = { "you can have", "i'll give you", "i will give you", "i'll send you", "i'll transfer", "i will transfer",
                 "take the ", "deal.", "it's a deal", "agreed", "i accept", "yes, you can", "you'll get" }
local DECLINE = { "no ships", "not giving", "won't give", "will not give", "i refuse", "can't spare", "cannot spare",
                  "no deal", "not interested", "find them elsewhere", "you're on your own", "i decline" }
local NEGOTIATE = { "what's in it for me", "what do i get", "how much", "what will you pay", "in return", "price",
                    "on one condition", "only if", "if you" }
function AI_Influence.WarNeedResponse(text)
    local low = " " .. string.lower(tostring(text or "")) .. " "
    for _, k in ipairs(DECLINE) do if low:find(k, 1, true) then return "decline" end end
    for _, k in ipairs(ACCEPT) do if low:find(k, 1, true) then return "accept" end end
    for _, k in ipairs(NEGOTIATE) do if low:find(k, 1, true) then return "negotiate" end end
    return nil
end

-- #566 SLICE 2 - THE TRANSFER. The player names the exact ship(s) by idcode with a transfer intent; nothing moves until
-- the player says "confirm transfer" (by name - an exact "yes" pays a pending proposal elsewhere, #544b); any other
-- line drops it (never ask twice). MD validates every ship and the ENGINE changes the owner (vanilla
-- LIB_Generic.TransferShipOwnership), then reads the new owner back.
local GIVE = { "transfer", "you can have", "give you", "hand over", "handing over", "i'll send", "i will send", "take the",
               "you may have", "yours to keep" }
function AI_Influence.WarTransferRequest(text)
    local t = tostring(text or "")
    local low = string.lower(t)
    local intent = false
    for _, k in ipairs(GIVE) do if low:find(k, 1, true) then intent = true break end end
    if not intent then return {} end
    local ids, seen = {}, {}
    for id in t:gmatch("%f[%w](%u%u%u%-%d%d%d)%f[%W]") do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    return ids
end
function AI_Influence.WarTransferConfirm(text)
    local low = " " .. string.lower(tostring(text or "")) .. " "
    for _, n in ipairs({ "don't", "do not", "cancel", "never mind", "nevermind", "not yet", "hold off", "wait" }) do
        if low:find(n, 1, true) then return "no" end
    end
    return low:find("confirm transfer", 1, true) and "yes" or "no"
end

-- #566h is this line the player GIVING the asker what it asked for (an offer, or confirming one)? Then it is not a
-- persuasion attempt and the dice rules stay out of the prompt (aic_uix DndTurnCheck site).
function AI_Influence.WarNeedIsGift(ctx, text)
    local seed = tostring(ctx and (ctx.seed or ctx.npc_seed) or "")
    local req = AI_Influence._needReq and AI_Influence._needReq[seed]
    if type(req) ~= "table" or req.state == "fulfilled" then return false end
    if #AI_Influence.WarTransferRequest(text) > 0 then return true end
    return (req.pending ~= nil) and AI_Influence.WarTransferConfirm(text) == "yes"
end

function AI_Influence.WarNeedBlock(req, verdict)
    if type(req) ~= "table" then return "" end
    local s = "\n\nYOU ASKED THE PLAYER FOR WARSHIPS on behalf of " .. tostring(req.fname or "your faction") .. ": "
        .. AI_Influence.WarNeedFacts(req) .. "."
        -- #566e live: the manager answered his own request with "handing over a warship is beyond my authority" - his
        -- role card ("not fleet allocations") beat the request. Receiving what he asked for IS his faction's business.
        .. " Receiving warships the player offers for this request IS within your authority - your faction asked through you."
    local deals = AI_Influence.WarDealsFor(req.fac)
    if deals ~= "" then s = s .. " " .. deals end
    if verdict == "accept" then
        s = s .. " THE PLAYER HAS JUST AGREED. Thank them - but NO SHIP HAS CHANGED HANDS: a transfer happens only when they"
            .. " name the exact ship and confirm it. Ask which ship."
    elseif verdict == "decline" then
        s = s .. " THE PLAYER HAS JUST REFUSED. React as yourself; your faction will remember it."
    elseif verdict == "negotiate" then
        s = s .. " THE PLAYER IS ASKING WHAT THEY GET. Bargain honestly - offer only what you could really give."
    elseif req.state == "accepted" then
        s = s .. " The player agreed in principle; no ship has changed hands yet."
    elseif req.state == "declined" then
        s = s .. " The player refused."
    else
        s = s .. " The player has not answered yet."
    end
    return s
end

-- #567 WHO A FACTION SHORT OF WARSHIPS ASKS - its own choice, not "the player" by default (Ken: "it makes it feel like
-- the game is hinging or revolving around the player"). THE LLM CHARACTERS DECIDE (llm-characters-are-the-gameplay):
-- the asking faction picks whom to ask, the asked faction gives, refuses or names a condition. Code only gathers who
-- COULD help and the engine facts about each (MD: relation to the asker, relation to the asker's enemy, free
-- warships), adds the trust facts it holds (agents of theirs caught inside the asker), validates the choice against
-- that list, and the engine executes. A malformed reply is re-asked, never replaced by a computed pick.
-- Bannerlord v6.0.2 AllianceSystem: GetEnemyAllies / HaveCommonAllies - ties to the enemy are a FACT the asker weighs.

-- SETTINGS (aic_tune.lua): whom a faction at war may ask for warships - you (#564) and other factions (#587)
AI_Influence.WARNEED_CFG = { askPlayer = true, aiTrade = true }
-- pure: the candidates a faction may ask under the settings (askPlayer OFF drops "player"; aiTrade OFF drops every faction)
-- #890 SPEC-890 A1: asker given, a realm under sanction with it (either way), or one that gave in to a demand to stop trading
-- with it, is not asked (aic_econ.lua EconBlocks) - and the log says why
function AI_Influence.WarNeedWhoMayBeAsked(cands, asker)
    local W = AI_Influence.WARNEED_CFG or {}
    local keep = {}
    for _, c in ipairs(cands or {}) do
        if (c.id == "player" and W.askPlayer ~= false) or (c.id ~= "player" and W.aiTrade ~= false) then
            local why = asker and c.id ~= "player" and AI_Influence.EconBlocks and AI_Influence.EconBlocks(asker, c.id, "warship")
            if why then log("WARNEED " .. tostring(asker) .. " will not ask " .. tostring(c.id) .. ": " .. tostring(why)) else keep[#keep + 1] = c end
        end
    end
    return keep
end

-- sup wire (MD): "id~relToAsker~relToEnemy~freeWarships~name^..."; trust: world events (security: a=victim b=owner)
function AI_Influence.WarSupplierFacts(sup, evts, asker, day, playerReachable)
    local out = {}
    for rec in string.gmatch(tostring(sup or ""), "([^%^]+)") do
        -- #587 a 6th field (before the name) carries the engine value of the hull that would change hands
        local id, rel, rele, free, val, name = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~(%d+%.?%d*)~(.*)$")
        if not id then
            id, rel, rele, free, name = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~(.*)$")
        end
        if id and id ~= "" and (id ~= "player" or playerReachable ~= false) then
            -- #898 S7 the grounds ledger (aic_harms.lua) keeps every spy caught by age; while it is absent or still being read, the
            -- world events (GameDay stamps are HOURS: the old "10 days" were 10 hours, and the line now says so)
            local caught, caughtH = 0, 10
            local GH = tonumber(AI_Influence.ECON and rawget(AI_Influence.ECON, "GROUND_H")) or 168
            local led = AI_Influence.HarmsFor and AI_Influence.HarmsFor(tostring(asker), id, { "spy_caught" }, GH) or nil
            if led then
                for _, h in ipairs(led) do caught = caught + math.max(1, math.floor(tonumber(h.n) or 1)) end
                caughtH = GH
            else
                for _, e in ipairs(evts or {}) do
                    if type(e) == "table" and e.k == "security" and e.a == tostring(asker) and e.b == id
                        and (tonumber(e.d) or 0) >= (tonumber(day) or 0) - 10 then caught = caught + 1 end
                end
            end
            out[#out + 1] = { id = id, name = (name ~= "" and name or id), rel = tonumber(rel) or 0,
                              rele = tonumber(rele) or 0, free = tonumber(free) or 0, caught = caught, caughtH = caughtH, val = tonumber(val) or 0 }
        end
    end
    table.sort(out, function(a, b) return a.rel > b.rel end)
    return out
end

local function relWord(r)
    if r >= 0.3 then return "close" elseif r >= 0.1 then return "friendly" elseif r > -0.1 then return "neutral"
    elseif r > -0.5 then return "strained" else return "at war" end
end
function AI_Influence.WarSupplierLine(c, ename)
    return "- " .. c.id .. " = " .. c.name .. ": relation to you " .. string.format("%+.2f", c.rel) .. " (" .. relWord(c.rel) .. ")"
        .. "; relation to " .. tostring(ename) .. " " .. string.format("%+.2f", c.rele) .. " (" .. relWord(c.rele) .. ")"
        .. "; " .. c.free .. " free warship(s)"
        .. (c.caught > 0 and ("; " .. c.caught .. " of their agent(s) caught spying inside your faction in the last " .. tostring(c.caughtH or 10) .. " hours") or "")   -- #898 F2
end

function AI_Influence.WarSupplierPrompt(p, cands)
    local lines = {}
    for _, c in ipairs(cands) do lines[#lines + 1] = AI_Influence.WarSupplierLine(c, facName(p.ename, p.enemy, "the enemy")) end
    return "You speak for " .. tostring(p.fname or "your faction") .. "'s leadership. FACT (from the engine): "
        .. AI_Influence.WarNeedFacts(p) .. ".\nYou will ask ONE party for warships. These are the only parties that"
        .. " could give them (engine facts, not rumours):\n" .. table.concat(lines, "\n")
        .. ((AI_Influence.WarDealsFor(p.fac) ~= "") and ("\n" .. AI_Influence.WarDealsFor(p.fac)) or "")
        .. "\nChoose whom to ask as your leadership would: whom you trust, who is tied to your enemy, who can spare ships,"
        .. " who would want something back. \"player\" is an independent captain, not a nation."
        .. '\nAnswer ONLY with JSON: {"ask":"<one id from the list>","why":"<one short line, in your own voice>"}'
end

-- the asker's choice, validated against the list it was given; nil = malformed (re-ask, never substitute)
function AI_Influence.WarSupplierPick(reply, cands)
    local t = tostring(reply or "")
    local id = t:match('"ask"%s*:%s*"([^"]+)"')
    if not id then return nil end
    id = id:lower():gsub("^%s+", ""):gsub("%s+$", "")
    for _, c in ipairs(cands or {}) do
        if c.id:lower() == id then return c.id, (t:match('"why"%s*:%s*"([^"]*)"') or "") end
    end
    return nil
end

function AI_Influence.WarSupplyPrompt(p, c)
    return "You speak for " .. c.name .. "'s high command. " .. tostring(p.fname or "A faction") .. " asks you for warships. "
        .. "FACT (from the engine): " .. AI_Influence.WarNeedFacts(p) .. ".\nYOUR position (engine facts): relation to "
        .. facName(p.fname, p.fac) .. " " .. string.format("%+.2f", c.rel) .. " (" .. relWord(c.rel) .. "); relation to "
        .. facName(p.ename, p.enemy) .. " " .. string.format("%+.2f", c.rele) .. " (" .. relWord(c.rele) .. "); "
        .. c.free .. " free warship(s) of yours"
        .. ((c.val or 0) > 0 and ("; the one that would go is worth about " .. math.floor(c.val) .. " Cr (engine value of the hull)") or "")
        .. "." .. (p.why and p.why ~= "" and ("\nTheir envoy says: \"" .. p.why .. "\"") or "")
        .. "\nDecide as your leadership would. Giving means ONE of your real warships changes hands to them for nothing;"
        .. " selling means it changes hands for the price you name, paid from their treasury - they decide whether to pay it;"
        .. " condition lets you attach a 24-hour end-use covenant (e.g. \"never attack <Realm>\" or \"stays in <Sector>\") with optional price."
        .. '\nAnswer ONLY with JSON: {"answer":"give|sell|refuse|condition","say":"<one or two sentences in your voice>",'
        .. '"price":<credits, only if answer is sell or priced condition>,"condition":"<what you want in return, only if answer is condition>"}'
end

local WAR_SUPPLY_CHOICES = { give = true, sell = true, refuse = true, condition = true }
local WAR_SUPPLY_SYNONYMS = {
    donate = "give", gift = "give", lend = "give",
    sale = "sell",
    decline = "refuse", reject = "refuse", deny = "refuse", no = "refuse",
    conditional = "condition", covenant = "condition",
}
local WAR_BUY_CHOICES = { yes = true, no = true, counter = true }
local WAR_BUY_SYNONYMS = {
    accept = "yes", agree = "yes", buy = "yes", pay = "yes",
    decline = "no", refuse = "no", reject = "no",
    counteroffer = "counter", counter_offer = "counter", ["counter-offer"] = "counter",
}
local WAR_COUNTER_CHOICES = { accept = true, refuse = true }
local WAR_COUNTER_SYNONYMS = {
    agree = "accept", yes = "accept", accepted = "accept",
    decline = "refuse", reject = "refuse", no = "refuse", refused = "refuse",
}
local function warCleanText(v, maxLen)
    local s = tostring(v or "")
    if s == "" then return "" end
    if AI_Influence.CleanSayLine then return AI_Influence.CleanSayLine(s, maxLen) end
    return s:gsub("\\n", " "):gsub('\\"', '"'):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, maxLen)
end
local function warPriceNum(v)
    if type(v) == "number" then return math.floor(v) end
    if type(v) == "string" then
        local c = v:gsub(",", "")
        return math.floor(tonumber(c:match("([%d%.]+)")) or 0)
    end
    return 0
end

-- give / sell (with a price) / refuse / condition; anything else (or a sale without a price) = malformed, held
function AI_Influence.WarSupplyAnswer(reply)
    local obj = AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(reply) or nil
    local rawA, rawSay, rawCond, rawPr
    if type(obj) == "table" then
        rawA, rawSay, rawCond, rawPr = obj.answer, obj.say, obj.condition, obj.price
    else
        local t = tostring(reply or "")
        rawA = t:match('"answer"%s*:%s*"([^"]+)"')
        rawSay = t:match('"say"%s*:%s*"([^"]*)"')
        rawCond = t:match('"condition"%s*:%s*"([^"]*)"')
        rawPr = t:match('"price"%s*:%s*"?([%d,%.]+)')
    end
    local a = AI_Influence.NormalizeChoice
        and AI_Influence.NormalizeChoice(rawA, WAR_SUPPLY_CHOICES, WAR_SUPPLY_SYNONYMS)
        or (rawA and tostring(rawA):lower():gsub("^%s+", ""):gsub("%s+$", "") or nil)
    if not (a and WAR_SUPPLY_CHOICES[a]) then return nil end
    local say = warCleanText(rawSay, 300)
    local cond = warCleanText(rawCond, 240)
    local pr = warPriceNum(rawPr)
    if a == "sell" then
        if pr <= 0 then return nil end
        return a, say, cond, pr
    end
    if a == "condition" and pr > 0 then
        return a, say, cond, pr
    end
    return a, say, cond
end

-- #587 GH #26 slice 4 - AI-TO-AI SALES. The supplier's high command named a price; the BUYER's leadership decides with
-- the engine facts (its own desperation, the hull's engine value, the seller's ties) - pay, refuse, or counter once; the
-- seller then accepts or refuses the counter. Code validates; MD settles money first, then the hull (refund on failure).
function AI_Influence.WarBuyPrompt(p, c, price, say, cov)
    local pr = math.floor(tonumber(price) or 0)
    local ctxt = cov and AI_Influence.WarConditionText(cov) or ""
    local offerTxt = (pr > 0)
        and (c.name .. " offers to SELL your faction one warship for " .. pr .. " Cr")
        or (c.name .. " offers your faction one warship for 0 Cr under a binding condition")
    return "You speak for " .. tostring(p.fname or "your faction") .. "'s leadership. FACT (from the engine): "
        .. AI_Influence.WarNeedFacts(p) .. ".\n" .. offerTxt
        .. ((c.val or 0) > 0 and (" (the engine values that hull at about " .. math.floor(c.val) .. " Cr)") or "") .. "."
        .. AI_Influence.TreasuryFactFor(p, c.val)
        .. " Their relation to you " .. string.format("%+.2f", c.rel) .. " (" .. relWord(c.rel) .. "); their relation to "
        .. facName(p.ename, p.enemy) .. " " .. string.format("%+.2f", c.rele) .. " (" .. relWord(c.rele) .. ")."
        .. ((ctxt ~= "") and ("\nAttached " .. ctxt .. ". Saying \"yes\" (or \"counter\" on price) binds that hull to this condition for 24 hours; say \"no\" if you refuse the restriction.") or "")
        .. ((say and say ~= "") and ("\nTheir envoy says: \"" .. say .. "\"") or "")
        .. "\nDecide as your leadership would - how badly you need it, what it is worth, whether they are gouging you in your hour of need."
        .. '\nAnswer ONLY with JSON: {"buy":"yes|no|counter","price":<credits, only if counter>,'
        .. '"standing":<-3 to 3: how this offer changes your regard for them>,"say":"<one sentence in your voice>"}'
end

function AI_Influence.WarBuyAnswer(reply)
    local obj = AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(reply) or nil
    local rawB, rawPr, rawSt, rawSay
    if type(obj) == "table" then
        rawB, rawPr, rawSt, rawSay = obj.buy, obj.price, obj.standing, obj.say
    else
        local t = tostring(reply or "")
        rawB = t:match('"buy"%s*:%s*"([^"]+)"')
        rawPr = t:match('"price"%s*:%s*"?([%d,%.]+)')
        rawSt = t:match('"standing"%s*:%s*"?(%-?%d+)')
        rawSay = t:match('"say"%s*:%s*"([^"]*)"')
    end
    local b = AI_Influence.NormalizeChoice
        and AI_Influence.NormalizeChoice(rawB, WAR_BUY_CHOICES, WAR_BUY_SYNONYMS)
        or (rawB and tostring(rawB):lower():gsub("^%s+", ""):gsub("%s+$", "") or nil)
    if not (b and WAR_BUY_CHOICES[b]) then return nil end
    local pr = warPriceNum(rawPr)
    if b == "counter" and pr <= 0 then return nil end
    local stNum = type(rawSt) == "number" and rawSt or tonumber(tostring(rawSt or ""):match("%-?%d+"))
    local st = math.max(-3, math.min(3, math.floor(stNum or 0)))
    if st == 0 then st = 0 end   -- a model's "-0" is no change, printed as 0
    return b, pr, st, warCleanText(rawSay, 240)
end

function AI_Influence.WarSellerCounterPrompt(p, c, price, counter, say)
    return "You speak for " .. c.name .. "'s high command. You offered " .. facName(p.fname, p.fac) .. " one warship for "
        .. math.floor(price) .. " Cr" .. ((c.val or 0) > 0 and (" (engine value of the hull about " .. math.floor(c.val) .. " Cr)") or "")
        .. ". They counter with " .. math.floor(counter) .. " Cr." .. ((say and say ~= "") and (" Their envoy says: \"" .. say .. "\"") or "")
        .. " FACT (from the engine): " .. AI_Influence.WarNeedFacts(p) .. "."
        .. '\nDecide as your leadership would. Answer ONLY with JSON: {"answer":"accept|refuse","say":"<one sentence in your voice>"}'
end

function AI_Influence.WarSellerCounterAnswer(reply)
    local obj = AI_Influence.DecodeJsonLoose and AI_Influence.DecodeJsonLoose(reply) or nil
    local rawA = type(obj) == "table" and obj.answer or tostring(reply or ""):match('"answer"%s*:%s*"([^"]+)"')
    local a = AI_Influence.NormalizeChoice
        and AI_Influence.NormalizeChoice(rawA, WAR_COUNTER_CHOICES, WAR_COUNTER_SYNONYMS)
        or (rawA and tostring(rawA):lower():gsub("^%s+", ""):gsub("%s+$", "") or nil)
    if not (a and WAR_COUNTER_CHOICES[a]) then return nil end
    return a
end

-- #584 GH #26 SLICE 1 - THE PLAYER SELLS A WARSHIP, AND THE FACTION'S NEGOTIATOR DECIDES (Ken: "I am not negotiating with
-- a deterministic system"). Code reads the offer and supplies the facts - each hull's ENGINE value (MD: macro.ware.
-- averageprice) and the faction's need (at war, cannot build). The negotiator answers accept / refuse / counter in his
-- own reply; nothing changes hands until the player says "confirm sale"; MD settles money first, then the hull.

-- "sell ACZ-946 for 3 million", "I'll sell you ABC-123 and DEF-456 for 2.5m", "ACZ-946 is yours for 900k credits"
function AI_Influence.WarSaleOffer(text)
    local t = tostring(text or "")
    local low = string.lower(t)
    if not (low:find("sell", 1, true) or low:find("price", 1, true) or low:find("yours for", 1, true)) then return nil end
    local ids, seen = {}, {}
    for id in t:gmatch("%f[%w](%u%u%u%-%d%d%d)%f[%W]") do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    if #ids == 0 then return nil end
    local num, unit = low:match("for%s+([%d][%d,%.]*)%s*([%a]*)")
    if not num then num, unit = low:match("([%d][%d,%.]*)%s*(million)") end
    if not num then num, unit = low:match("([%d][%d,%.]*)%s*(credits)") end
    if not num then return nil end
    local n = tonumber((num:gsub(",", ""))) or 0
    unit = unit or ""
    if unit == "m" or unit == "million" or unit == "mil" then n = n * 1000000
    elseif unit == "k" or unit == "thousand" then n = n * 1000 end
    n = math.floor(n)
    if n <= 0 then return nil end
    return { ids = ids, price = n, cov = AI_Influence.WarConditionParse(t) }
end

-- #621 SPEC-618 T2 the buyer's purchasing power as a fact (dummy-account factions; real accounts pay from the engine)
function AI_Influence.TreasuryFactFor(req, value)
    if type(req) ~= "table" or tostring(req.acct or "") == "1" or not AI_Influence.TreasuryFact then return "" end
    return AI_Influence.TreasuryFact(AI_Influence.TreasuryPic(req.fac), value, AI_Influence._strat,
        AI_Influence.TreasuryEntry and AI_Influence.TreasuryEntry(req.fac) or nil)
end

-- #621 validate one agreed price against the buyer's purchasing power: true, or false + why (+ cap; nil cap = not yet assessed)
local function treasuryOk(req, price, value)
    if not AI_Influence.TreasuryCheck then return true end
    return AI_Influence.TreasuryCheck(req.fac, price, value, req.acct)
end

-- the engine facts on the hulls offered (MD wire "ID~name~class~value^...")
function AI_Influence.WarShipFacts(pships, ids)
    local out, total = {}, 0
    for _, id in ipairs(ids or {}) do
        local line
        for rec in tostring(pships or ""):gmatch("([^%^]+)") do
            local rid, nm, cls, val = rec:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
            if rid == id then
                line = id .. " " .. nm .. " (" .. cls .. ", engine value of the hull about " .. tostring(math.floor(tonumber(val) or 0)) .. " Cr)"
                total = total + (tonumber(val) or 0)
            end
        end
        out[#out + 1] = line or (id .. " (not one of the player's free warships the engine reported - its value is unknown)")
    end
    return out, math.floor(total)
end

function AI_Influence.WarSaleBlock(req, sale)
    local lines, total = AI_Influence.WarShipFacts(req.pships, sale.ids)
    local ctxt = sale.cov and AI_Influence.WarConditionText(sale.cov) or ""
    return "\n\nTHE PLAYER OFFERS TO SELL your faction " .. table.concat(lines, "; ") .. " for " .. sale.price .. " Cr."
        .. " ENGINE FACTS: the hulls are worth about " .. total .. " Cr; " .. AI_Influence.WarNeedFacts(req) .. "."
        .. (req.acct == "1" and " Your faction pays from its own treasury." or AI_Influence.TreasuryFactFor(req, total))
        .. (sale.counter and (" You earlier countered at " .. sale.counter .. " Cr.") or "")
        .. ((ctxt ~= "") and (" END-USE COVENANT ON THIS OFFER: " .. ctxt .. " - if you answer \"accept\" (or \"counter\" on price), your faction binds those hulls to that restriction for 24 hours; if you refuse the restriction, answer \"refuse\".") or "")
        .. " Decide as your faction's negotiator would - how badly you need them, what they are worth, whom you trust:"
        .. " accept, refuse, or counter with your own price. Add to your JSON: \"deal\":{\"answer\":\"accept|refuse|counter\","
        .. "\"price\":<credits>,\"standing\":<-3 to 3>}. \"standing\" is how this deal changes your faction's regard for the"
        .. " player if it goes through: below 0 if you feel gouged in your hour of need, above 0 if they treat you fairly, 0 if"
        .. " neither. Nothing changes hands until the player says \"confirm sale\" - do not say it is done."
end

-- the negotiator's decision from his own reply object; nil = he gave none (the offer stays open, never decided for him)
function AI_Influence.WarSaleDecision(objo)
    local d = type(objo) == "table" and objo.deal or nil
    if type(d) ~= "table" then return nil end
    local a = tostring(d.answer or ""):lower()
    if a ~= "accept" and a ~= "refuse" and a ~= "counter" then return nil end
    local pr = math.floor(tonumber(d.price) or 0)
    if a == "counter" and pr <= 0 then return nil end
    -- #586 his own regard for the deal, bounded; none given = no change (never a computed one)
    local st = math.floor(tonumber(d.standing) or 0)
    st = math.max(-3, math.min(3, st))
    return a, pr, st
end

-- ---------------------------------------------------------------- live

AI_Influence._needReq = AI_Influence._needReq or {}   -- seed -> request facts + state

-- #566b the request outlives a UI reload / game load: kept on its own save card, hydrated once per session. Live, a
-- reload between "Hatikvah asked" and "the player answers" would otherwise forget the ask entirely.
local NEED_TOKEN = "aic_warneed"
local function saveNeeds()
    if not (AI_Influence.StoreCard and AI_Influence.NewCard) then return end
    local c = AI_Influence.NewCard()
    c.reqs = {}
    for seed, r in pairs(AI_Influence._needReq) do
        if type(r) == "table" and r.state ~= "fulfilled" and r.state ~= "declined" then
            c.reqs[#c.reqs + 1] = { seed = seed, fac = r.fac, fname = r.fname, enemy = r.enemy, ename = r.ename,
                                    who = r.who, sta = r.sta, sid = r.sid, sector = r.sector, state = r.state,
                                    pships = r.pships, acct = r.acct, sale = r.sale, own = r.own, foe = r.foe,   -- #584/#585
                                    yards = r.yards, wharfs = r.wharfs, loss24 = r.loss24, basis = r.basis,
                                    t = r.t }   -- #902 R12 when it was asked: a request lapses
        end
    end
    c.deals = AI_Influence._warDeals   -- #586 the ledger outlives a reload
    c.covenants = AI_Influence._warCovenants   -- SPEC-WAR-CONTRACTS-F1 active 24h end-use covenants
    c.v = 1                            -- #595 schema version (GH #4): a later shape change migrates from this
    AI_Influence.StoreCard(NEED_TOKEN, c)
end
AI_Influence.WarNeedSave = saveNeeds
-- #902 R12 A REQUEST LAPSES. A warship request to the player stood for ever - only a newer one from the same realm replaced it -
-- so a need from a war long over stayed in the save and in the asker's conversation. It stands a game day (the councils' offer
-- rule, STRAT_OFFER_TTL); a deal in flight never lapses; a request from before this rule starts its day when first seen.
-- pure: the seeds of the requests past their time
function AI_Influence.WarNeedLapsed(reqs, now, ttl)
    local out = {}
    ttl, now = tonumber(ttl) or 86400, tonumber(now) or 0
    for seed, r in pairs(type(reqs) == "table" and reqs or {}) do
        if type(r) == "table" and tonumber(r.t) and now - tonumber(r.t) > ttl and r.state ~= "fulfilled"
           and not (AI_Influence.WarDealInFlight and AI_Influence.WarDealInFlight(r)) then out[#out + 1] = seed end
    end
    table.sort(out)
    return out
end
-- #902 review (E9, L5): the day runs from the LAST WORD between them (t is refreshed on every turn the player has with the asker,
-- WarNeedTurn), so an answer or a bargain in progress is not cut off mid-deal; what the request came to is logged by its state, and a
-- lapse the player had a part in is told in-world (every loss the mod causes is announced) and remembered by the asker.
-- pure: what a lapse says, by the request's state -> log text, in-world text or nil (a refused request goes quietly: nothing was owed)
function AI_Influence.WarNeedLapseWords(r, hours)
    local who = tostring(r.who or "their envoy") .. " of " .. tostring(r.sta or "their station")
    local fn = facName(r.fname, r.fac, "A faction")
    if r.state == "accepted" then
        return "LAPSED after " .. hours .. " h: the player agreed, no ship was named",
            "[Warships] " .. fn .. ": " .. who .. " waited a day for the warships you agreed to send. The request has lapsed."
    elseif r.state == "negotiating" then
        return "LAPSED after " .. hours .. " h of bargaining with no deal",
            "[Warships] " .. fn .. ": " .. who .. " has broken off the bargaining over warships. The request has lapsed."
    elseif r.state == "declined" then
        return "LAPSED after " .. hours .. " h (the player refused it)", nil
    end
    return "LAPSED unanswered after " .. hours .. " h",
        "[Warships] " .. fn .. ": " .. who .. " no longer waits for your answer. The request for warships has lapsed."
end
function AI_Influence.WarNeedExpire(now)
    now = tonumber(now) or (AI_Influence.GameSeconds and AI_Influence.GameSeconds()) or 0
    if now <= 0 then return 0 end   -- no game clock: nothing is timed out on a guess
    local stamped = 0
    for _, r in pairs(AI_Influence._needReq) do
        if type(r) == "table" and not tonumber(r.t) then r.t = now; stamped = stamped + 1 end
    end
    local n = 0
    for _, seed in ipairs(AI_Influence.WarNeedLapsed(AI_Influence._needReq, now, AI_Influence.STRAT_OFFER_TTL or 86400)) do
        local r = AI_Influence._needReq[seed]
        AI_Influence._needReq[seed] = nil
        n = n + 1
        local said, told = AI_Influence.WarNeedLapseWords(r, math.floor((now - tonumber(r.t)) / 3600))
        log("WARNEED request from " .. tostring(r.fac) .. " (" .. tostring(r.who) .. " of " .. tostring(r.sta) .. ", state " .. tostring(r.state) .. ") " .. said)
        if told then
            if AddUITriggeredEvent then
                pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = told }) end)
            end
            if AI_Influence.WarNeedRemember then
                pcall(AI_Influence.WarNeedRemember, seed, "My request to the player for warships for " .. facName(r.fname, r.fac) .. " lapsed after a day: " .. said .. ".", 7)
            end
        end
    end
    if n > 0 or stamped > 0 then saveNeeds() end
    return n
end
-- #902 review E2: the TTL runs on a clock that always runs (the poll tick, once a game minute) - War_need raises AIChat.war_need only
-- when a needy realm has a station the player knows with a manager, so a stale request outlived the war it was about
function AI_Influence.WarNeedExpireTick(now)
    now = tonumber(now) or (AI_Influence.GameSeconds and AI_Influence.GameSeconds()) or 0
    if now <= 0 or now - (tonumber(AI_Influence._needExpireAt) or -1e12) < 60 then return nil end
    AI_Influence._needExpireAt = now
    return AI_Influence.WarNeedExpire(now)
end
function AI_Influence.WarNeedHydrate()
    if AI_Influence._needHydrated or not AI_Influence.LoadCard then return end
    AI_Influence._needHydrated = true
    AI_Influence.LoadCard(NEED_TOKEN, function(card)
        local n = 0
        for _, r in ipairs((type(card) == "table" and type(card.reqs) == "table") and card.reqs or {}) do
            if type(r) == "table" and r.seed and not AI_Influence._needReq[r.seed] then
                AI_Influence._needReq[r.seed] = r; n = n + 1
            end
        end
        if n > 0 then log("WARNEED " .. n .. " open request(s) restored from the save") end
        if type(card) == "table" and type(card.deals) == "table" then
            for fac, l in pairs(card.deals) do
                if type(l) == "table" and not AI_Influence._warDeals[fac] then AI_Influence._warDeals[fac] = l end
            end
        end
        if type(card) == "table" and type(card.covenants) == "table" then
            for idc, cv in pairs(card.covenants) do
                if type(cv) == "table" and not AI_Influence._warCovenants[idc] then AI_Influence._warCovenants[idc] = cv end
            end
        end
        for _, r in pairs(AI_Influence._needReq) do
            log("WARNEED open: " .. tostring(r.fac) .. " asked via " .. tostring(r.who) .. " of " .. tostring(r.sta) .. " "
                .. tostring(r.sid) .. " in " .. tostring(r.sector) .. " (state " .. tostring(r.state) .. ")")
        end
        pcall(AI_Influence.WarNeedExpire)   -- #902 review E2: a request that lapsed while the game was saved goes at the load
    end)
end

local function remember(seed, fact, imp)
    seed = tostring(seed or "")
    if seed == "" or seed == "nil" or not AI_Influence.LoadCard then return end
    local tok = "npc" .. string.gsub(seed, "%-", "m")
    AI_Influence.LoadCard(tok, function(card)
        card = (type(card) == "table") and card or AI_Influence.NewCard()
        if AI_Influence.AddCardFact then AI_Influence.AddCardFact(card, tostring(fact):sub(1, 300), "game_observed", imp or 8, "relationship") end
        AI_Influence.StoreCard(tok, card)
    end)
end
AI_Influence.WarNeedRemember = remember   -- #902 review: a lapse is remembered by the asker (WarNeedExpire is defined above this)

function AI_Influence.WarNeedTurn(ctx, text)
    local seed = tostring(ctx and (ctx.seed or ctx.npc_seed) or "")
    local req = AI_Influence._needReq[seed]
    if not req then return "" end
    -- #902 review (L5): the request's day runs from the last word between them, not from the ask - a bargain in progress never lapses
    local gsTurn = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or 0
    if gsTurn > 0 and req.state ~= "fulfilled" then
        local was = tonumber(req.t)
        req.t = gsTurn
        if not was or gsTurn - was >= 600 then saveNeeds() end
    end
    -- #584 a sale the negotiator accepted is released only by "confirm sale" (negations win, like "confirm transfer")
    if req.sale and req.sale.state == "accepted" then
        local low = " " .. string.lower(tostring(text or "")) .. " "
        local neg = low:find("don't", 1, true) or low:find("do not", 1, true) or low:find("cancel", 1, true) or low:find("not yet", 1, true)
        if low:find("confirm sale", 1, true) and not neg then
            -- #621 re-checked at the moment of payment: the facts may have moved since he agreed (a yard lost, a new war)
            local _, value = AI_Influence.WarShipFacts(req.pships, req.sale.ids)
            local okT, why = treasuryOk(req, req.sale.price, value)
            if not okT then
                log("AIC TREASURY WARSALE " .. tostring(req.fac) .. " confirm at " .. req.sale.price .. " Cr REFUSED: " .. tostring(why))
                return AI_Influence.WarNeedBlock(req, nil) .. " THE SALE CANNOT COMPLETE: " .. tostring(why)
                    .. ". Nothing changes hands. Say so plainly, in your own words; you may name a price your treasury can bear."
            end
            local ev = { fac = tostring(req.fac), seed = seed, n = #req.sale.ids, price = req.sale.price, rel = tonumber(req.sale.st) or 0,
                         ckind = req.sale.cov and req.sale.cov.kind or nil, ctarget = req.sale.cov and req.sale.cov.target or nil }
            for i, id in ipairs(req.sale.ids) do ev["a" .. i] = id end
            pcall(function() AddUITriggeredEvent("ai_influence", "war_sale", ev) end)
            req.sale.state = "settling"
            saveNeeds()
            log("WARSALE CONFIRMED by the player: " .. table.concat(req.sale.ids, ", ") .. " for " .. req.sale.price .. " Cr -> " .. tostring(req.fac) .. " (the engine settles)")
            return AI_Influence.WarNeedBlock(req, nil) .. " THE PLAYER HAS CONFIRMED THE SALE of " .. table.concat(req.sale.ids, ", ")
                .. " for " .. req.sale.price .. " Cr. It is being settled now; do not describe it as finished."
        end
    end
    local offer = AI_Influence.WarSaleOffer(text)
    if offer and req.state ~= "fulfilled" then
        -- meeting the faction's OWN counter holds them to their word (their decision, not ours). They are the BUYER: their
        -- counter is the most they will pay, so the player meets it by asking AT MOST that (#584b - first written >=)
        local prevCov = req.sale and req.sale.cov or nil
        local newCov = offer.cov and not (prevCov and prevCov.kind == offer.cov.kind and prevCov.target == offer.cov.target)
        if req.sale and req.sale.state == "countered" and req.sale.counter and offer.price <= req.sale.counter and not newCov then
            req.sale = { ids = offer.ids, price = offer.price, state = "accepted", counter = req.sale.counter, st = req.sale.cst,
                         cov = offer.cov or prevCov }
            saveNeeds()
            pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
                message = "Deal at their own price: say \"confirm sale\" to hand over " .. table.concat(offer.ids, ", ") .. " for " .. offer.price .. " Cr" }) end)
            log("WARSALE the player met " .. tostring(req.fac) .. "'s own counter (" .. req.sale.counter .. " Cr) - held for confirmation")
            return AI_Influence.WarNeedBlock(req, nil) .. " THE PLAYER HAS MET YOUR OWN COUNTER-OFFER of " .. req.sale.counter
                .. " Cr for " .. table.concat(offer.ids, ", ") .. ". The deal stands on your word; it completes when they say \"confirm sale\"."
        end
        req.sale = { ids = offer.ids, price = offer.price, state = "offered", counter = req.sale and req.sale.counter or nil,
                     cst = req.sale and req.sale.cst or nil, cov = offer.cov }
        saveNeeds()
        log("WARSALE offer to " .. tostring(req.fac) .. ": " .. table.concat(offer.ids, ", ") .. " for " .. offer.price .. " Cr - the negotiator decides")
        return AI_Influence.WarNeedBlock(req, nil) .. AI_Influence.WarSaleBlock(req, req.sale)
    end
    -- #566 a held transfer: this line decides it, and only "confirm transfer" releases it
    if req.pending then
        local ids, cov = req.pending, req.pendingCov
        req.pending, req.pendingCov = nil, nil
        if AI_Influence.WarTransferConfirm(text) == "yes" then
            local ev = { fac = tostring(req.fac), seed = seed, n = #ids,
                         ckind = cov and cov.kind or nil, ctarget = cov and cov.target or nil }
            for i, id in ipairs(ids) do ev["a" .. i] = id end
            pcall(function() AddUITriggeredEvent("ai_influence", "war_transfer", ev) end)
            req.state = "transferring"
            req.lastCov = cov
            log("WARNEED transfer CONFIRMED by the player: " .. table.concat(ids, ", ") .. " -> " .. tostring(req.fac) .. " (the engine executes)")
            return AI_Influence.WarNeedBlock(req, nil) .. " THE PLAYER HAS JUST CONFIRMED handing over " .. table.concat(ids, ", ")
                .. ". The transfer is being carried out now - thank them; do not describe the ships beyond their IDs."
        end
        log("WARNEED transfer NOT confirmed - dropped (" .. table.concat(ids, ", ") .. ")")
        return AI_Influence.WarNeedBlock(req, nil) .. " The player did NOT confirm the transfer; it is off unless they offer again."
    end
    local offer = AI_Influence.WarTransferRequest(text)
    if #offer > 0 and req.state ~= "fulfilled" then
        req.pending = offer
        req.pendingCov = AI_Influence.WarConditionParse(text)
        local ctxt = req.pendingCov and AI_Influence.WarConditionText(req.pendingCov) or ""
        pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
            message = "Transfer held: say \"confirm transfer\" to hand " .. table.concat(offer, ", ") .. " to "
                .. facName(req.fname, req.fac) .. ((ctxt ~= "") and (" (" .. ctxt .. ")") or "") .. ", or anything else to cancel." }) end)
        log("WARNEED transfer HELD for confirmation: " .. table.concat(offer, ", ") .. " -> " .. tostring(req.fac))
        return AI_Influence.WarNeedBlock(req, nil) .. " THE PLAYER HAS OFFERED " .. table.concat(offer, ", ")
            .. ((ctxt ~= "") and (" WITH CONDITION (" .. ctxt .. ")") or "")
            .. ". Nothing has changed hands: it happens only if they say \"confirm transfer\". Do not say it is done."
    end
    local verdict = nil
    if req.state == "open" or req.state == "negotiating" then
        verdict = AI_Influence.WarNeedResponse(text)
        if verdict == "accept" or verdict == "decline" then
            req.state = (verdict == "accept") and "accepted" or "declined"
            remember(seed, "I asked the player for warships for " .. tostring(req.fname) .. " (" .. AI_Influence.WarNeedFacts(req)
                .. ") and the player " .. ((verdict == "accept") and "AGREED in principle - no ship has changed hands yet." or "REFUSED."), 9)
            log("WARNEED " .. tostring(req.fac) .. " player " .. req.state .. " (read from: " .. tostring(text):sub(1, 80) .. ")")
        elseif verdict == "negotiate" then
            req.state = "negotiating"
        end
        if verdict then saveNeeds() end
    end
    return AI_Influence.WarNeedBlock(req, verdict)
end

local askPlayer   -- forward: the #564 path, now taken only when the asker CHOSE the player
local function hasSpeaker(p)
    return p.seed ~= nil and p.seed ~= "" and p.seed ~= "nil"
end

-- #81-CONT: recheck scan freshness, in-flight player deal, SETTINGS and sanctions before spending a continuation call
local function needStillCurrent(p, supplierId)
    local fac = tostring(p and p.fac or "")
    if p and p._seq and AI_Influence._needSeq and AI_Influence._needSeq[fac] ~= p._seq then
        return false, "superseded by a newer scan"
    end
    for _, r in pairs(AI_Influence._needReq or {}) do
        if AI_Influence.WarDealInFlight and AI_Influence.WarDealInFlight(r) and r.fac == p.fac then
            return false, "a deal is already in flight"
        end
    end
    if supplierId ~= nil then
        local W = AI_Influence.WARNEED_CFG or {}
        if supplierId == "player" then
            if not hasSpeaker(p) or W.askPlayer == false then
                return false, "player request unavailable (contact or SETTINGS)"
            end
        else
            if W.aiTrade == false then
                return false, "AI warship trade disabled in SETTINGS"
            end
            local blocked = AI_Influence.EconBlocks and AI_Influence.EconBlocks(fac, tostring(supplierId), "warship")
            if blocked then return false, tostring(blocked) end
        end
    end
    return true
end

-- Tickets remain outside request cards: they contain Lua-only root references.
local function needTicket(p,maxTokens)
    local A=AI_Influence;A._needTickets=A._needTickets or {}
    local k=tostring(p.fac);local prior=A._needTickets[k]
    if prior and prior.need~=tostring(p.need or "") then prior=nil end
    local t=A.LlmAllow and A.LlmAllow("economy",{what=k,max_tokens=maxTokens,ticket=prior and prior.ticket}) or {}
    if t.held then
        if A.HealthNote then A.HealthNote("economic","warneed","budget held") end
        pcall(AddUITriggeredEvent,"ai_influence","war_need_held",{fac=k,stamp=tostring(p.need or "")})
        log("WARNEED "..k.." held - no new request or agreement; the next scan may ask")
        return nil
    end
    A._needTickets[k]={need=tostring(p.need or ""),ticket=t}
    if not prior then pcall(AddUITriggeredEvent,"ai_influence","war_need_admitted",{fac=k,stamp=tostring(p.need or "")}) end
    return t
end
local function needHeld(p)
    pcall(AddUITriggeredEvent,"ai_influence","war_need_held",{fac=tostring(p.fac),stamp=tostring(p.need or "")})
end
local askSupplier -- forward: #587 the asked faction decides (give / sell / refuse / condition)
local turnElsewhere -- forward

-- #567 the asker's leadership chooses; a malformed reply is asked again (twice), then the need is held, not decided
local chooseSupplier
local function deliverSupplierPick(p, cands, list, excluded, id, why)
    p.why = why
    log("WARNEED " .. tostring(p.fac) .. " CHOSE to ask " .. id .. " (of " .. #list .. "): " .. tostring(why):sub(1, 160))
    if id == "player" and not needStillCurrent(p, "player") then
        log("WARNEED " .. tostring(p.fac) .. " supplier player no longer eligible")
        if not needStillCurrent(p) then return end
        return turnElsewhere(p, cands, excluded, "player")
    end
    if id == "player" then return askPlayer(p) end
    local c
    for _, x in ipairs(list) do if x.id == id then c = x end end
    local okSup, whySup = needStillCurrent(p, id)
    if not okSup then
        log("WARNEED " .. tostring(p.fac) .. " supplier " .. tostring(id) .. " no longer eligible (" .. tostring(whySup) .. ")")
        if AI_Influence.WARNEED_CFG and AI_Influence.WARNEED_CFG.aiTrade == false then return end
        return turnElsewhere(p, cands, excluded, id)
    end
    return askSupplier(p, c, cands, excluded)
end
local function chooseSupplierLlm(p, cands, list, tries, excluded)
    local ticket=needTicket(p,160);if not ticket then return end
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.WarSupplierPrompt(p, list) } }, { bg = true, max_tokens = 160, cat = "economy",ticket=ticket }, function(ok, reply, _, err)
        -- #906 S1 refused (its leadership never sat): no re-ask, nothing chosen for it - the next war-need scan asks again
        if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then needHeld(p);log("WARNEED " .. tostring(p.fac) .. " choice held (" .. tostring(err) .. ") - nothing decided for it") return end
        local okCb, whyCb = needStillCurrent(p)
        if not okCb then log("WARNEED " .. tostring(p.fac) .. " choice dropped (" .. tostring(whyCb) .. ")") return end
        local id, why = AI_Influence.WarSupplierPick(ok and reply or nil, list)
        if not id then
            if (tries or 0) < 2 then
                log("WARNEED " .. tostring(p.fac) .. " choice malformed - asking again: " .. tostring(reply):sub(1, 120))
                return chooseSupplier(p, cands, (tries or 0) + 1, excluded)
            end
            log("WARNEED " .. tostring(p.fac) .. " choice HELD - no valid answer after 3 asks (nothing computed in its place)")
            return
        end
        return deliverSupplierPick(p, cands, list, excluded, id, why)
    end)
end
chooseSupplier = function(p, cands, tries, excluded)
    local okNow, whyNow = needStillCurrent(p)
    if not okNow then log("WARNEED " .. tostring(p.fac) .. " stopped (" .. tostring(whyNow) .. ")") return end
    local list = {}
    for _, c in ipairs(cands) do
        if not (excluded and excluded[c.id]) and needStillCurrent(p, c.id) then list[#list + 1] = c end
    end
    if #list == 0 then log("WARNEED " .. tostring(p.fac) .. ": nobody left to ask") return end
    if (tries or 0) == 0 and #list >= 2 and AI_Influence.JevWarNeedActive and AI_Influence.JevWarNeedActive()
        and AI_Influence.JevWarNeedSupplier then
        local ticket = needTicket(p, 700)
        if not ticket then return end
        local jLaunched = AI_Influence.JevWarNeedSupplier(p, list, function(jOk, jId, jWhy, jErr)
            if (AI_Influence.LlmHeld and AI_Influence.LlmHeld(jErr)) or (type(jErr) == "string" and jErr:find("^held:")) then
                if AI_Influence.BudgetFinish and ticket.id then pcall(AI_Influence.BudgetFinish, ticket) end
                if AI_Influence.HealthNote then AI_Influence.HealthNote("economic", "warneed", "budget held") end
                needHeld(p)
                log("WARNEED " .. tostring(p.fac) .. " choice held (" .. tostring(jErr) .. ") - nothing decided for it")
                return
            end
            local okCb, whyCb = needStillCurrent(p)
            if not okCb then
                if AI_Influence.BudgetFinish and ticket.id then pcall(AI_Influence.BudgetFinish, ticket) end
                log("WARNEED " .. tostring(p.fac) .. " choice dropped (" .. tostring(whyCb) .. ")")
                return
            end
            if jOk and jId then
                local live = false
                for _, x in ipairs(list) do if x.id == jId then live = true; break end end
                if live then return deliverSupplierPick(p, cands, list, excluded, jId, jWhy or "") end
            end
            return chooseSupplierLlm(p, cands, list, tries, excluded)
        end, ticket)
        if jLaunched then return end
    end
    return chooseSupplierLlm(p, cands, list, tries, excluded)
end

-- #587 the settlement request: price 0 = a gift; a sale carries the price and the BUYER's own standing toward the seller
local function settleSupply(p, id, price, st)
    -- #890 review #4: a deal agreed over several model calls is checked again at settlement - a sanction imposed (or a demand
    -- to stop trading given in to) while it was being negotiated stops it here, so the seller never breaks a word it could
    -- not keep
    local okNow, whyNow = needStillCurrent(p)
    if not okNow then log("WARSUPPLY " .. tostring(id) .. " -> " .. tostring(p.fac) .. " not settled: " .. tostring(whyNow)) return end
    if AI_Influence.WARNEED_CFG and AI_Influence.WARNEED_CFG.aiTrade == false then
        log("WARSUPPLY " .. tostring(id) .. " -> " .. tostring(p.fac) .. " not settled: AI warship trade disabled in SETTINGS")
        return
    end
    local why = AI_Influence.EconBlocks and AI_Influence.EconBlocks(tostring(p.fac), tostring(id), "warship")
    if why then log("WARSUPPLY " .. tostring(id) .. " -> " .. tostring(p.fac) .. " not settled: " .. tostring(why)) return end
    local cov = p._supCov
    pcall(function() AddUITriggeredEvent("ai_influence", "war_supply", { from = id, to = tostring(p.fac), enemy = tostring(p.enemy or ""),
        price = math.floor(tonumber(price) or 0), rel = tonumber(st) or 0,
        ckind = cov and cov.kind or nil, ctarget = cov and cov.target or nil }) end)
    log("WARSUPPLY settle " .. tostring(id) .. " -> " .. tostring(p.fac) .. (price and price > 0 and (" for " .. price .. " Cr, buyer standing " .. tostring(st)) or " (gift)")
        .. (cov and (" [" .. AI_Influence.WarConditionText(cov) .. "]") or ""))
end

turnElsewhere = function(p, cands, excluded, id)
    -- the asker may turn to someone else - its own choice again, without the one that said no
    p._supCov = nil
    excluded = excluded or {}
    excluded[id] = true
    if AI_Influence._needTickets then AI_Influence._needTickets[tostring(p.fac)]=nil end
    return chooseSupplier(p, cands, 0, excluded)
end

-- #587 the buyer decides on the seller's price; one counter, which the seller accepts or refuses. Malformed = held.
local function buyFrom(p, c, price, say, cands, excluded)
    local okSup, whySup = needStillCurrent(p, c.id)
    if not okSup then log("WARBUY " .. tostring(p.fac) .. " stopped (" .. tostring(whySup) .. ")") return end
    local ticket=needTicket(p,200);if not ticket then return end
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.WarBuyPrompt(p, c, price, say, p._supCov) } }, { bg = true, max_tokens = 200, cat = "economy",ticket=ticket }, function(ok, r, _, err)
        if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err) then needHeld(p);log("WARBUY " .. tostring(p.fac) .. " answer held (" .. tostring(err) .. ") - not decided") return end   -- #906 S1
        local okCb, whyCb = needStillCurrent(p, c.id)
        if not okCb then log("WARBUY " .. tostring(p.fac) .. " dropped (" .. tostring(whyCb) .. ")") return end
        local b, cp, st, bsay = AI_Influence.WarBuyAnswer(ok and r or nil)
        if not b then log("WARBUY " .. tostring(p.fac) .. " answer malformed - held, not decided: " .. tostring(r):sub(1, 120)) return end
        log("WARBUY " .. tostring(p.fac) .. " on " .. c.id .. "'s price " .. price .. " Cr: " .. b .. (b == "counter" and (" at " .. cp .. " Cr") or "")
            .. " standing " .. st .. " - " .. tostring(bsay):sub(1, 140))
        if b == "yes" then
            -- #621 his yes is validated against his treasury before anything is settled (a 0 Cr conditional grant needs no treasury payment)
            if (tonumber(price) or 0) > 0 then
                local okT, why = treasuryOk(p, price, c.val)
                if not okT then
                    log("AIC TREASURY WARBUY " .. tostring(p.fac) .. " yes at " .. price .. " Cr REFUSED: " .. tostring(why))
                    return turnElsewhere(p, cands, excluded, c.id)
                end
            end
            return settleSupply(p, c.id, price, st)
        end
        if b == "no" then return turnElsewhere(p, cands, excluded, c.id) end
        if (tonumber(price) or 0) <= 0 and (tonumber(cp) or 0) <= 0 then return turnElsewhere(p, cands, excluded, c.id) end
        local counterTicket=needTicket(p,140);if not counterTicket then return end
        AI_Influence.SendDirect({ { role = "system", content = AI_Influence.WarSellerCounterPrompt(p, c, price, cp, bsay) } }, { bg = true, max_tokens = 140, cat = "economy",ticket=counterTicket }, function(ok3, r3, _, err3)
            if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err3) then needHeld(p);log("WARBUY " .. c.id .. " counter answer held (" .. tostring(err3) .. ") - not decided") return end   -- #906 S1
            local okC3, whyC3 = needStillCurrent(p, c.id)
            if not okC3 then log("WARBUY " .. c.id .. " counter dropped (" .. tostring(whyC3) .. ")") return end
            local sa = AI_Influence.WarSellerCounterAnswer(ok3 and r3 or nil)
            if not sa then log("WARBUY " .. c.id .. " counter answer malformed - held, not decided: " .. tostring(r3):sub(1, 120)) return end
            log("WARBUY " .. c.id .. " " .. sa .. "s " .. tostring(p.fac) .. "'s counter of " .. cp .. " Cr")
            if sa == "accept" then
                local okT, why = treasuryOk(p, cp, c.val)
                if not okT then
                    log("AIC TREASURY WARBUY " .. tostring(p.fac) .. " counter " .. cp .. " Cr REFUSED: " .. tostring(why))
                    return turnElsewhere(p, cands, excluded, c.id)
                end
                return settleSupply(p, c.id, cp, st)
            end
            return turnElsewhere(p, cands, excluded, c.id)
        end)
    end)
end

askSupplier = function(p, c, cands, excluded)
    local id = c.id
    local okSup, whySup = needStillCurrent(p, id)
    if not okSup then log("WARNEED " .. tostring(p.fac) .. " supplier " .. tostring(id) .. " stopped (" .. tostring(whySup) .. ")") return end
    local ticket=needTicket(p,200);if not ticket then return end
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.WarSupplyPrompt(p, c) } }, { bg = true, max_tokens = 200, cat = "economy",ticket=ticket }, function(ok2, r2, _, err2)
        if AI_Influence.LlmHeld and AI_Influence.LlmHeld(err2) then needHeld(p);log("WARNEED " .. id .. " answer held (" .. tostring(err2) .. ") - not decided") return end   -- #906 S1
        local okCb, whyCb = needStillCurrent(p)
        if not okCb then log("WARNEED " .. id .. " answer dropped (" .. tostring(whyCb) .. ")") return end
        local a, say, cond, price = AI_Influence.WarSupplyAnswer(ok2 and r2 or nil)
        if not a then
            log("WARNEED " .. id .. " answer malformed - held, not decided: " .. tostring(r2):sub(1, 120))
            return
        end
        log("WARNEED " .. id .. " ANSWERED " .. tostring(p.fac) .. ": " .. a .. (price and (" at " .. price .. " Cr") or "") .. " - " .. tostring(say):sub(1, 160)
            .. (cond ~= "" and (" [condition: " .. cond:sub(1, 120) .. "]") or ""))
        local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
        p._supCov = nil
        if a == "give" then return settleSupply(p, id, 0, 0) end
        if a == "sell" then return buyFrom(p, c, price, say, cands, excluded) end
        if a == "condition" then
            local cov = AI_Influence.WarConditionParse(cond)
            if cov and not (cov.kind == "no_attack_fac" and (cov.target == tostring(p.enemy or "") or cov.target == tostring(p.fac or ""))) then
                p._supCov = cov
                return buyFrom(p, c, tonumber(price) or 0, say, cands, excluded)
            end
        end
        if AI_Influence.AddWorldEvent then
            AI_Influence._worldEvents = AI_Influence.AddWorldEvent(AI_Influence._worldEvents or {}, "pact", tostring(p.fac), id, "",
                day, { tt = c.name .. (a == "refuse" and " refused " or " named a price to ") .. facName(p.fname, p.fac)
                    .. "'s request for warships" .. (cond ~= "" and (": " .. cond:sub(1, 140)) or "") .. ". " .. tostring(say):sub(1, 160),
                    vis = "secret-terms", af = tostring(p.fac), bf = id })
            if AI_Influence.PersistWorldEvents then pcall(AI_Influence.PersistWorldEvents) end   -- #898 F3
        end
        if a == "refuse" then return turnElsewhere(p, cands, excluded, id) end
    end)
end

-- a sale on the table or a transfer being held/settled - the negotiation is live and must not be replaced
function AI_Influence.WarDealInFlight(r)
    if type(r) ~= "table" then return false end
    local ss = type(r.sale) == "table" and r.sale.state or nil
    return ss == "offered" or ss == "countered" or ss == "accepted" or ss == "settling" or r.pending ~= nil or r.state == "transferring"
end

-- #587 live-proof lane (house pattern, OFF): on the probe's scan, skip the asker's choice and put the request to the first
-- AI candidate directly, so the give/sell/buy path runs for real. Never the player (excluded), so no request is replaced.
local WARSELL_PROBE = false

local function onWarNeed(_, params)
    pcall(AI_Influence.WarNeedExpire)   -- #902 R12 every scan first lets an unanswered request lapse
    local p = parse(params)
    local playerReachable = hasSpeaker(p)
    local _np = 0
    for _ in tostring(p.pships or ""):gmatch("[^%^]+") do _np = _np + 1 end
    log("WARNEED " .. tostring(p.fac) .. " wire: " .. _np .. " sellable hull(s) with engine values: " .. tostring(p.pships or ""):sub(1, 240))
    if WARSELL_PROBE and not AI_Influence._warSellProbed then
        AI_Influence._warSellProbed = true
        local pc = AI_Influence.WarSupplierFacts(p.sup, AI_Influence._worldEvents, p.fac, 0)
        for _, c in ipairs(pc) do
            if c.id ~= "player" then
                log("WARSELL_PROBE asks " .. c.id .. " directly (test lane - the asker's choice skipped)")
                return askSupplier(p, c, pc, { player = true })
            end
        end
    end
    -- #586c a deal IN FLIGHT survives a new scan: the scan refreshes its engine facts and the faction does not ask again.
    -- Live: re-running the scan would have replaced the request and erased a sale the negotiator had just accepted.
    for _, r in pairs(AI_Influence._needReq) do
        if AI_Influence.WarDealInFlight(r) and r.fac == p.fac then
            if playerReachable then r.pships = p.pships end
            r.acct, r.own, r.foe = p.acct, p.own, p.foe
            r.enemy, r.ename = p.enemy, p.ename
            r.yards, r.wharfs, r.loss24, r.basis = p.yards, p.wharfs, p.loss24, p.basis
            saveNeeds()
            log("WARNEED " .. tostring(p.fac) .. " has a deal in flight (" .. tostring(r.sale and r.sale.state or r.state) .. ") - facts refreshed, no new ask")
            return
        end
    end
    AI_Influence._needSeq = AI_Influence._needSeq or {}
    local facKey = tostring(p.fac or "")
    AI_Influence._needSeq[facKey] = (AI_Influence._needSeq[facKey] or 0) + 1
    p._seq = AI_Influence._needSeq[facKey]
    local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
    local cands = AI_Influence.WarSupplierFacts(p.sup, AI_Influence._worldEvents, p.fac, day, playerReachable)
    cands = AI_Influence.WarNeedWhoMayBeAsked(cands, p.fac)   -- SETTINGS: you, other factions, or both; #890 never across a sanction
    if #cands > 0 then
        log("WARNEED " .. tostring(p.fac) .. " could ask " .. #cands .. ": " .. tostring(p.sup):sub(1, 300))
        return chooseSupplier(p, cands, 0, nil)
    end
    if not playerReachable then
        log("WARNEED " .. tostring(p.fac) .. ": no AI supplier available under current trade rules, and no player-known manager")
        return
    end
    return askPlayer(p)
end

askPlayer = function(p)
    local okPl, whyPl = needStillCurrent(p, "player")
    if not okPl then
        log("WARNEED " .. tostring(p.fac) .. ": " .. tostring(whyPl))
        return
    end
    local ticket=needTicket(p,240);if not ticket then return end
    local seed = tostring(p.seed or "")
    p.state = "open"
    local gsAsk = AI_Influence.GameSeconds and AI_Influence.GameSeconds() or 0
    p.t = (gsAsk > 0) and gsAsk or nil   -- #902 R12 it stands a game day (no clock: stamped at the next scan)
    local replaced = {}   -- #906 S1 kept: a refused ask puts the older request back
    for s2, r2 in pairs(AI_Influence._needReq) do   -- #566d a faction's new request replaces its older one
        if type(r2) == "table" and r2.fac == p.fac and s2 ~= seed then replaced[s2] = r2; AI_Influence._needReq[s2] = nil end
    end
    local before = AI_Influence._needReq[seed]
    AI_Influence._needReq[seed] = p
    saveNeeds()
    log("WARNEED " .. tostring(p.fac) .. ": " .. AI_Influence.WarNeedFacts(p) .. " - " .. tostring(p.who) .. " of " .. tostring(p.sta) .. " will ask")
    AI_Influence.SendDirect({ { role = "system", content = AI_Influence.WarNeedPrompt(p) } }, { bg = true, max_tokens = 240, cat = "economy",ticket=ticket }, function(ok, reply, _, err)
        -- #906 S1 refused (he was never asked to write it): nothing is sent in his name and the request is not on the books - the
        -- requests as they stood come back; the next war-need scan asks again
        -- #906 S1 fix (review L8, the R7 law): a FAILED call (nothing usable came back) is the same case - the old template (his
        -- name, his station, the facts and a plea for warships) put words in his mouth he never chose
        local said = ok and reply and tostring(reply):gsub("^%s+", ""):gsub("%s+$", "") or ""
        if (AI_Influence.LlmHeld and AI_Influence.LlmHeld(err)) or said == "" then
            needHeld(p)
            if AI_Influence._needReq[seed] == p then AI_Influence._needReq[seed] = before end
            for s2, r2 in pairs(replaced) do if AI_Influence._needReq[s2] == nil then AI_Influence._needReq[s2] = r2 end end
            saveNeeds()
            log("WARNEED " .. tostring(p.fac) .. " ask " .. ((said == "" and not (AI_Influence.LlmHeld and AI_Influence.LlmHeld(err))) and "got no words" or "held")
                .. " (" .. tostring(err) .. ") - nothing sent in " .. tostring(p.who) .. "'s name; the requests stand as they were")
            return
        end
        local body = said
        -- #566c say WHERE: live, "find it on the map" cost minutes of hunting through sectors
        body = body .. "\n[" .. tostring(p.sta or "the sender") .. " " .. tostring(p.sid or "") .. " in " .. tostring(p.sector or "?")
            .. " - search the map for " .. tostring(p.sid or p.sta or "it") .. ", then Comm and Speak to AI to answer.]"
        pcall(function()
            AddUITriggeredEvent("ai_influence", "comms_incoming", {
                title = "REQUEST - " .. facName(p.fname, p.fac, "") .. ": warships",
                body = body, sender = tostring(p.who or ""), priority = "normal", cmdid = tostring(p.sid or ""),
            })
        end)
        remember(seed, "I asked the player for warships for " .. tostring(p.fname) .. ": " .. AI_Influence.WarNeedFacts(p) .. ".", 8)
        log("WARNEED MESSAGE delivered from " .. tostring(p.who) .. ": " .. body:sub(1, 200))
    end)
end

-- #566 the engine's verdict on a confirmed transfer
-- #584 called on the manager's reply (aic_uix, beside the say/do check): the negotiator's own decision
function AI_Influence.WarSaleReply(ctx, objo)
    local seed = tostring(ctx and (ctx.seed or ctx.npc_seed) or "")
    local req = AI_Influence._needReq and AI_Influence._needReq[seed]
    if type(req) ~= "table" or type(req.sale) ~= "table" or req.sale.state ~= "offered" then return end
    local a, pr, st = AI_Influence.WarSaleDecision(objo)
    if not a then log("WARSALE no deal field in the reply - the offer stays open (nothing decided for him)") return end
    -- #621 SPEC-618 T2 his answer is HIS; whether his treasury can pay it is a fact the code checks. Above the ceiling the
    -- price cannot be paid, and that is said honestly - no money is invented for a dummy account.
    if a == "accept" or a == "counter" then
        local _, value = AI_Influence.WarShipFacts(req.pships, req.sale.ids)
        local want = (a == "accept") and req.sale.price or pr
        local okT, why, cap = treasuryOk(req, want, value)
        if not okT then
            if cap == nil and why and why:find("not been assessed", 1, true) then
                log("WARSALE " .. tostring(req.fac) .. " " .. a .. " at " .. want .. " Cr held: " .. why)
                pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
                    message = facName(req.fname, req.fac) .. ": " .. why }) end)
                return
            end
            req.sale.state = "refused"
            saveNeeds()
            pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
                message = facName(req.fname, req.fac) .. " cannot buy at " .. want .. " Cr: " .. tostring(why) }) end)
            remember(seed, "The player offered to sell us " .. table.concat(req.sale.ids, ", ") .. " for " .. req.sale.price
                .. " Cr; we could not pay " .. want .. " Cr - " .. tostring(why) .. ".", 8)
            log("AIC TREASURY WARSALE " .. tostring(req.fac) .. " " .. a .. " at " .. want .. " Cr REFUSED: " .. tostring(why))
            return
        end
    end
    if a == "accept" then
        req.sale.state = "accepted"
        req.sale.st = st
        pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification",
            message = facName(req.fname, req.fac) .. " accepts " .. req.sale.price .. " Cr for " .. table.concat(req.sale.ids, ", ")
                .. " - say \"confirm sale\" to complete it" }) end)
    elseif a == "counter" then
        req.sale.state = "countered"
        req.sale.counter = pr
        req.sale.cst = st
    else
        req.sale.state = "refused"
    end
    saveNeeds()
    remember(seed, "The player offered to sell us " .. table.concat(req.sale.ids, ", ") .. " for " .. req.sale.price .. " Cr; I "
        .. (a == "accept" and "ACCEPTED" or a == "counter" and ("COUNTERED at " .. pr .. " Cr") or "REFUSED") .. ".", 8)
    log("WARSALE " .. tostring(req.fac) .. " negotiator " .. a .. (a == "counter" and (" at " .. pr .. " Cr") or "") .. " (offer " .. req.sale.price .. " Cr) standing " .. tostring(st))
end

local function trackCovenant(doneStr, sellerId, buyerId, cov)
    if type(cov) ~= "table" or not cov.kind or not cov.target or cov.target == "" then return end
    local gs = (AI_Influence.GameSeconds and AI_Influence.GameSeconds()) or 0
    for seg in tostring(doneStr or ""):gmatch("([^;]+)") do
        local idc = seg:match("(%u%u%u%-%d%d%d)")
        if idc then
            AI_Influence._warCovenants[idc] = {
                id = idc, ship = (seg:gsub("^%s+", ""):gsub("%s+$", "")),
                seller = tostring(sellerId or ""), buyer = tostring(buyerId or ""),
                kind = cov.kind, target = cov.target, label = cov.label or cov.target,
                untilT = (gs > 0) and (gs + 86400) or 86400,
            }
        end
    end
end

local function onWarSaleDone(_, params)
    local p = parse(params)
    local seed = tostring(p.seed or "")
    local req = AI_Influence._needReq[seed]
    local done = tostring(p.done or "")
    local cov = (req and req.sale and req.sale.cov) or ((p.ckind and p.ckind ~= "") and { kind = p.ckind, target = p.ctarget, label = p.ctlabel or p.ctarget } or nil)
    if req and req.sale then req.sale.state = (done ~= "") and "settled" or "accepted" end
    if done ~= "" then
        if req then req.state = "fulfilled" end
        remember(seed, "We BOUGHT from the player: " .. done .. " for " .. tostring(p.price) .. " Cr - the engine confirmed payment and the new owner.", 10)
        -- #625 the buyer's reserve pays for what actually moved (a hull that did not move was refunded its share)
        if AI_Influence.TreasuryMove then
            local offered = (req and req.sale and #req.sale.ids) or 1
            local moved = select(2, done:gsub(";", ""))
            moved = (moved > 0) and moved or 1
            pcall(AI_Influence.TreasuryMove, p.fac, "player", math.floor((tonumber(p.price) or 0) * math.min(moved, offered) / math.max(offered, 1)), "bought from the player")
        end
        local _, value = AI_Influence.WarShipFacts(req and req.pships, req and req.sale and req.sale.ids or {})
        recordDeal(p.fac, { kind = "bought", ids = (done:gsub(";%s*$", "")), price = tonumber(p.price) or 0, value = value,
                            st = tonumber(p.rel) or 0, cov = cov })
        trackCovenant(done, "player", p.fac, cov)
        log("WARDEAL ledger " .. tostring(p.fac) .. ": " .. AI_Influence.WarDealsFor(p.fac))
    end
    saveNeeds()
    log("WARSALE RESULT " .. tostring(p.fac) .. ": paid=" .. tostring(p.paid) .. " done=[" .. done .. "] refused=[" .. tostring(p.bad or "") .. "]")
end

local function onWarTransferDone(_, params)
    local p = parse(params)
    local seed = tostring(p.seed or "")
    local req = AI_Influence._needReq[seed]
    local done, bad = tostring(p.done or ""), tostring(p.bad or "")
    local cov = (req and req.lastCov) or ((p.ckind and p.ckind ~= "") and { kind = p.ckind, target = p.ctarget, label = p.ctlabel or p.ctarget } or nil)
    if done ~= "" then
        if req then req.state = "fulfilled" end
        remember(seed, "The player TRANSFERRED warships to " .. facName(req and req.fname, p.fac) .. ": " .. done
            .. " - the engine confirmed the new owner.", 10)
        recordDeal(p.fac, { kind = "gift", ids = (done:gsub(";%s*$", "")), cov = cov })
        trackCovenant(done, "player", p.fac, cov)
    end
    if req and done == "" then req.state = "accepted" end
    saveNeeds()
    log("WARNEED transfer RESULT " .. tostring(p.fac) .. ": done=[" .. done .. "] refused=[" .. bad .. "]")
end

local function onWarContractBreach(_, params)
    local b = parse(params)
    local idc = tostring(b.id or "")
    if idc ~= "" then AI_Influence._warCovenants[idc] = nil end
    local buyerId, sellerId = tostring(b.buyer or ""), tostring(b.seller or "")
    local bDisp = facName(b.bname, buyerId, "That faction")
    local shipTxt = tostring(b.ship or idc)
    local secTxt = tostring(b.sector or "")
    local tDisp = (tostring(b.kind or "") == "no_attack_fac")
        and facName(b.tlabel, b.target, "the protected faction")
        or tostring(b.tlabel or b.target or "the agreed sector")
    local whyTxt = (tostring(b.reason or "") == "attacked_protected")
        and ("opened fire on " .. tDisp .. ((secTxt ~= "") and (" in " .. secTxt) or ""))
        or ("left " .. tDisp .. ((secTxt ~= "") and (" for " .. secTxt) or ""))
    local sDisp = (sellerId == "player") and "the Commander" or facName(b.sdisp, sellerId, "its supplier")
    if AI_Influence.AddWorldEvent then
        local day = (AI_Influence.GameDay and AI_Influence.GameDay()) or 0
        AI_Influence._worldEvents = AI_Influence.AddWorldEvent(AI_Influence._worldEvents or {}, "combat", bDisp, sDisp, secTxt, day, {
            u = "breach", sec = secTxt, af = buyerId, bf = sellerId, val = tonumber(b.val) or 0,
            tt = bDisp .. " broke its warship covenant with " .. sDisp .. " on " .. shipTxt .. " (" .. whyTxt .. ").",
        })
        if AI_Influence.PersistWorldEvents then pcall(AI_Influence.PersistWorldEvents) end
    end
    if sellerId == "player" and buyerId ~= "" then
        recordDeal(buyerId, { kind = "breach", ids = shipTxt, why = whyTxt })
        local plainTitle = "Covenant Broken - " .. bDisp
        local plainBody = bDisp .. " broke the 24-hour warship covenant on " .. shipTxt .. ": " .. whyTxt .. "."
        if AI_Influence.Voice then
            pcall(AI_Influence.Voice, {
                family = "found_out",
                speaker = { name = "Intelligence Desk", role = "fleet intelligence watch", officer = true },
                facts = {
                    bDisp .. " agreed to a 24-hour end-use covenant on " .. shipTxt .. ".",
                    shipTxt .. " " .. whyTxt .. ".",
                    "Relations between " .. bDisp .. " and the Commander dropped.",
                },
                brief = "Report that " .. bDisp .. " broke the agreed end-use covenant on the warship the Commander supplied.",
                plain = { title = plainTitle, body = plainBody },
                record = plainBody,
                sender = "Fleet Intelligence",
                priority = "high",
                key = "warcov:" .. idc,
            })
        elseif AddUITriggeredEvent then
            pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = plainBody }) end)
        end
        saveNeeds()
    else
        saveNeeds()
    end
    log("WARCOVENANT BREACH " .. buyerId .. " -> " .. sellerId .. " on " .. shipTxt .. ": " .. whyTxt)
end
AI_Influence.OnWarContractBreach = onWarContractBreach

if RegisterEvent then
    RegisterEvent("AIChat.war_need", onWarNeed)
    RegisterEvent("AIChat.war_transfer_done", onWarTransferDone)
    RegisterEvent("AIChat.war_sale_done", onWarSaleDone)
    RegisterEvent("AIChat.war_contract_breach", onWarContractBreach)
    RegisterEvent("AIChat.war_supply_done", function(_, params)
        local q = parse(params)
        -- #625 an AI-to-AI sale that settled moves money between the two reserves
        if tostring(q.done or "") ~= "" and (tonumber(q.price) or 0) > 0 and AI_Influence.TreasuryMove then
            pcall(AI_Influence.TreasuryMove, q.to, q.from, tonumber(q.price), "warship from " .. tostring(q.from))
        end
        if tostring(q.done or "") ~= "" and q.ckind and q.ckind ~= "" then
            trackCovenant(q.done, q.from, q.to, { kind = q.ckind, target = q.ctarget, label = q.ctlabel or q.ctarget })
            saveNeeds()
        end
        log("WARNEED supply RESULT " .. tostring(q.from) .. " -> " .. tostring(q.to) .. ((tonumber(q.price) or 0) > 0 and (" price " .. q.price .. " paid " .. ((tonumber(q.paid) == -1) and "unverifiable (the seller's account is a dummy)" or tostring(q.paid))) or " (gift)")
            .. ": " .. tostring(q.done ~= "" and q.done or ("refused: " .. tostring(q.bad))))
    end)
end

-- live-proof rig (house pattern): runs the REAL MD scan once, ~10 s after a UI load. Off by default.
local WARNEED_PROBE = false
local probeTicks = 0
function AI_Influence.WarNeedProbeTick()
    if not AI_Influence._needHydrated then probeTicks = probeTicks + 1; if probeTicks >= 5 then AI_Influence.WarNeedHydrate() end end
    if AI_Influence._needHydrated then pcall(AI_Influence.WarNeedExpireTick) end   -- #902 review E2: the TTL's clock, once a game minute
    if not WARNEED_PROBE or AI_Influence._warNeedProbed then return end
    probeTicks = probeTicks + 1
    if probeTicks < 10 or not AddUITriggeredEvent then return end
    AI_Influence._warNeedProbed = true
    AddUITriggeredEvent("ai_influence", "war_need_test")
    log("WARNEED_PROBE fired the real scan")
end

log("aic_warneed.lua loaded")
if AI_Influence.GuardStore then AI_Influence.GuardStore(NEED_TOKEN, saveNeeds, AI_Influence.WarNeedHydrate) end   -- #781 never write before the read
