-- aic_confirm.lua - ASK, DON'T GUESS: REVERSIBILITY FIRST (#544, GH #9, SPEC-370 slice 1).
--
-- SPEC-370's strictest row: "the request is destructive or hard to undo - executes immediately". A real officer
-- confirms an irreversible order before carrying it out. So a conversation order set that contains a destructive
-- step is HELD on the officer's card instead of dispatched; the player sees "awaiting your confirmation" (the
-- existing refusal-notice path), and his NEXT line decides, read deterministically: yes releases the held set as it
-- was built (never rebuilt - SPEC-370 rule 3), anything else drops it (rule 4: never ask twice). Every hold is
-- logged as AIC AMBIGUOUS so the rate is measurable (rule 5).
-- SPEND A (Ken 2026-10-27, reconcile P1-P3/P8/P16): "officers NEVER spend money - only the player, a governor or a faction
-- council decides; the military REQUESTS." The verbs that spend the player's credits live here too: a conversation order set
-- whose spending the player's own line did not name is held exactly like a destructive one (his second press), the mission he
-- gives is stamped with whether his words named trade or supply (MD keeps it on the mandate: Spend_gate), and the officer's
-- own dispatches (plan review, NPCACT) drop those verbs before they leave Lua. tools/spendgate_test.py.
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}

local function log(msg)
    if DebugError then DebugError("[AICHAT][CONFIRM] " .. tostring(msg)) end
end

-- verbs that cannot simply be undone by the next order
local DESTRUCTIVE = { disband = true, scrap = true, release = true, dismiss = true }
AI_Influence.DESTRUCTIVE_VERBS = DESTRUCTIVE
AI_Influence.CONFIRM_ON = true   -- SETTINGS (aic_tune.lua): OFF = a destructive order is carried out without asking

-- the destructive verbs in a flat order payload (v1..vn)
function AI_Influence.PayloadDestructive(p)
    local out = {}
    if type(p) ~= "table" or AI_Influence.CONFIRM_ON == false then return out end
    for k = 1, tonumber(p.n) or 0 do
        local v = tostring(p["v" .. k] or ""):lower()
        if DESTRUCTIVE[v] then out[#out + 1] = v end
    end
    return out
end

-- SPEND A: verbs that spend credits -> the kind of spending. buy = wares at a price; trade/autotrade/middleman = TradeRoutine
-- and Middleman buy legs; resupply/rearm = GetSupplies (pays up to the ware's maximum price); supply_fleet/resupply_fleet =
-- RestockSubordinates (replacement ships). sell / sell_best are income and are not here.
local SPEND_VERBS = { buy = "buy", trade = "trade", autotrade = "trade", middleman = "trade",
                      resupply = "supply", rearm = "supply", supply_fleet = "supply", resupply_fleet = "supply" }
AI_Influence.SPEND_VERBS = SPEND_VERBS
-- supply_fleet / resupply_fleet (RestockSubordinates: replacement ships) are the PLAYER's order only - never an officer's own,
-- whatever his orders name (MD Spend_gate refuses them on every cmdid dispatch too)
local FLEET_VERBS = { supply_fleet = true, resupply_fleet = true }
AI_Influence.SPEND_FLEET_VERBS = FLEET_VERBS
-- a WING role that buys: "trade" under a station or a resupplier is vanilla TradeRoutine on the commander's wares
-- (lib.request.orders.xml:250-256); "supply" is SupplyFleet, which buys with GetSupplies (order.supply.xml:219)
local ROLE_KIND = { trade = "trade", trading = "trade", supply = "supply", supplyfleet = "supply", resupply = "supply" }
local KINDS = { "supply", "trade", "buy" }
AI_Influence.SPEND_KINDS = KINDS
-- the words with which the PLAYER names each kind (Lua patterns, matched at a word's start)
local SPEND_WORDS = {
    buy = { "buy%f[%A]", "buys%f[%A]", "buying%f[%A]", "bought%f[%A]", "purchas%a*", "procur%a*" },
    trade = { "trade%f[%A]", "trades%f[%A]", "traded%f[%A]", "trading%f[%A]", "autotrad%a*", "middlem[ae]n%f[%A]",
              "make money", "making money" },
    supply = { "resuppl%a*", "re%-suppl%a*", "supply%f[%A]", "supplies%f[%A]", "supplied%f[%A]", "supplying%f[%A]",
               "rearm%a*", "re%-arm%a*", "restock%a*", "ammo%f[%A]", "ammunition", "reload%a*", "replenish%a*",
               "top up", "top off", "top them up", "top them off" },
}
-- a NAME or an idiom is not his word for it (fixer, engine 1 / laws 2): "escort our traders", "patrol the trade lanes",
-- "hunt the raiders of our supply convoys", "destroy their supply depot", "buy me some time"
local SPEND_NOT_NAMED = {
    "%f[%a]trad%a*%s+stations?", "%f[%a]trad%a*%s+posts?", "%f[%a]trad%a*%s+ports?", "%f[%a]trad%a*%s+hubs?",
    "%f[%a]trad%a*%s+lanes?", "%f[%a]trad%a*%s+routes?", "%f[%a]trad%a*%s+ships?", "%f[%a]trad%a*%s+convoys?",
    "%f[%a]trad%a*%s+partners?", "%f[%a]trad%a*%s+wars?", "%f[%a]trad%a*%s+deals?", "%f[%a]trad%a*%s+agreements?",
    "%f[%a]trad%a*%s+embargo%a*", "%f[%a]trad%a*%s+guilds?",
    "%f[%a]suppl%a*%s+convoys?", "%f[%a]suppl%a*%s+depots?", "%f[%a]suppl%a*%s+ships?", "%f[%a]suppl%a*%s+lines?",
    "%f[%a]suppl%a*%s+routes?", "%f[%a]suppl%a*%s+chains?", "%f[%a]suppl%a*%s+hubs?", "%f[%a]suppl%a*%s+stations?",
    "%f[%a]suppl%a*%s+bases?", "%f[%a]suppl%a*%s+caches?", "%f[%a]suppl%a*%s+dumps?", "%f[%a]suppl%a*%s+freighters?",
    "%f[%a]suppl%a*%s+haulers?", "%f[%a]suppl%a*%s+trains?", "%f[%a]suppl%a*%s+drops?", "%f[%a]suppliers?%f[%A]",
    "%f[%a]buy%s+time%f[%A]", "%f[%a]buy%s+%a+%s+time%f[%A]", "%f[%a]buy%s+%a+%s+%a+%s+time%f[%A]",
}
-- a word he says NOT to do: "do not buy or trade anything", "don't resupply", "no need to resupply" (up to 4 words back in
-- the same clause); "stop trading", "forget the trade" (2 words back); "buy nothing" (the word after); "supply: none"
local NEG_WIDE = { ["not"] = true, no = true, never = true, without = true, nothing = true, none = true, nor = true, neither = true }
local NEG_NEAR = { stop = true, cease = true, quit = true, halt = true, forget = true, cancel = true, belay = true, avoid = true, ["end"] = true }
local NEG_AFTER = { nothing = true, none = true }
local NONE_VAL = { none = true, no = true, nothing = true, ["nil"] = true, never = true }
local function kindOfWord(w)
    local s = " " .. tostring(w or "") .. " "
    for _, k in ipairs(KINDS) do
        for _, p in ipairs(SPEND_WORDS[k]) do
            if s:find("%s" .. p) then return k end
        end
    end
    return nil
end
-- pure: the kinds of spending the player's line names (1) or forbids (-1); a kind he does not mention is absent.
-- A kind named anywhere in his line counts as named, even if another clause forbids it.
function AI_Influence.SpendKinds(text)
    local res, neg = {}, {}
    local low = " " .. string.lower(tostring(text or "")) .. " "
    low = low:gsub("n't%f[%A]", " not"):gsub("%f[%a]dont%f[%A]", "do not"):gsub("%f[%a]wont%f[%A]", "will not")
    -- the composer's "supply: none" / "trade: no"
    low = low:gsub("(%a+)%s*:%s*(%a+)", function(lab, val)
        if NONE_VAL[val] then
            local k = kindOfWord(lab)
            if k then neg[k] = true; return " | " end
        end
        return nil
    end)
    for _, p in ipairs(SPEND_NOT_NAMED) do low = low:gsub(p, " ") end
    low = low:gsub("[%.;!%?,:]", " | "):gsub("%s%-+%s", " | ")
    for _, w in ipairs({ "but", "then", "instead", "however" }) do low = low:gsub("%f[%a]" .. w .. "%f[%A]", " | ") end
    for _, k in ipairs(KINDS) do
        for _, p in ipairs(SPEND_WORDS[k]) do
            local init = 1
            while true do
                local s, e = low:find("%f[%a]" .. p, init)
                if not s then break end
                init = e + 1
                local clause = low:sub(1, s - 1):match("([^|]*)$") or ""
                local words = {}
                for w in clause:gmatch("%a+") do words[#words + 1] = w end
                local negated = false
                for i = #words, math.max(1, #words - 3), -1 do if NEG_WIDE[words[i]] then negated = true end end
                for i = #words, math.max(1, #words - 1), -1 do if NEG_NEAR[words[i]] then negated = true end end
                local after = low:sub(e + 1):match("^%s*(%a+)")
                if after and NEG_AFTER[after] then negated = true end
                if negated then neg[k] = true else res[k] = 1 end
            end
        end
    end
    for k in pairs(neg) do if res[k] == nil then res[k] = -1 end end
    return res
end
-- pure: does the player's line name spending of this kind (nil = any kind)? A station's name, a convoy, an idiom or a
-- "do not" is not his word for it.
function AI_Influence.SpendNamed(text, kind)
    local k = AI_Influence.SpendKinds(text)
    if kind ~= nil then return k[kind] == 1 end
    for _, v in pairs(k) do if v == 1 then return true end end
    return false
end
-- pure: the kind of spending one order step commits (nil = none) - a money verb, or a wing given a trade/supply role
function AI_Influence.StepSpendKind(o)
    if type(o) ~= "table" then return nil end
    local v = tostring(o.verb or ""):lower()
    if SPEND_VERBS[v] then return SPEND_VERBS[v] end
    if v == "wing" then return ROLE_KIND[tostring(o.role or ""):lower()] end
    return nil
end
-- pure: the spend verbs in a flat order payload (v1..vn)
function AI_Influence.PayloadSpend(p)
    local out = {}
    if type(p) ~= "table" then return out end
    for k = 1, tonumber(p.n) or 0 do
        local v = tostring(p["v" .. k] or ""):lower()
        if SPEND_VERBS[v] then out[#out + 1] = v end
    end
    return out
end
-- pure: the spend verbs whose kind the player's line did not name - his officer chose them, so they wait for his press
function AI_Influence.PayloadUnnamedSpend(p, text)
    local out, k = {}, AI_Influence.SpendKinds(text)
    for _, v in ipairs(AI_Influence.PayloadSpend(p)) do
        if k[SPEND_VERBS[v]] ~= 1 then out[#out + 1] = v end
    end
    return out
end
-- the line the player gives stamps his mission (MD Spend_stamp keeps it on his mandate): per kind, 1 = his words name it,
-- -1 = his words forbid it, 0 = not mentioned (MD carries his earlier word forward unless this is a NEW operation order);
-- spend = 1 when any kind is named; spnew = 1 when the line is a new phased operation order (his words then decide alone)
function AI_Influence.SpendStamp(p, text)
    if type(p) ~= "table" then return p end
    local k = AI_Influence.SpendKinds(text)
    p.sps, p.spt, p.spb = k.supply or 0, k.trade or 0, k.buy or 0
    p.spend = (k.supply == 1 or k.trade == 1 or k.buy == 1) and 1 or 0
    local okO, op = pcall(function() return AI_Influence.PlanFromOrderText and AI_Influence.PlanFromOrderText(text) end)
    p.spnew = (okO and op) and 1 or 0
    return p
end
-- pure: the kinds the player's own orders allow, from a review's "spend=supply,trade," (true = every kind, for tests)
local function kindSet(allowed)
    if allowed == true then return { supply = true, trade = true, buy = true } end
    local s = {}
    if type(allowed) == "table" then for k, v in pairs(allowed) do if v then s[k] = true end end return s end
    for w in tostring(allowed or ""):gmatch("%a+") do s[w:lower()] = true end
    return s
end
-- pure: an officer's OWN order list without the steps that spend, except the kinds the player's own orders allow (`allowed`:
-- "supply,trade" / a set / true / false). supply_fleet and resupply_fleet are always dropped (the player's order only).
-- Returns the kept list, the dropped verbs, and the dropped steps. The governor's review does not call this (P9's lane).
function AI_Influence.DropSpendSteps(orders, allowed)
    if type(orders) ~= "table" then return orders, {}, {} end
    local ok = kindSet(allowed)
    local out, dropped, steps = {}, {}, {}
    for _, o in ipairs(orders) do
        local k = AI_Influence.StepSpendKind(o)
        local v = (type(o) == "table") and tostring(o.verb or ""):lower() or ""
        if k and (FLEET_VERBS[v] or not ok[k]) then
            dropped[#dropped + 1] = v
            steps[#steps + 1] = o
        else
            out[#out + 1] = o
        end
    end
    return out, dropped, steps
end
-- the officer's own steps that were dropped go to MD as a REQUEST, not an order: Spend_gate's report half runs there (his
-- in-world line, "AIC SPEND refused <verb> <ship> (own initiative)", the request held for his next report up the chain)
function AI_Influence.SpendReport(cmdid, steps, src)
    if type(steps) ~= "table" or #steps == 0 or tostring(cmdid or "") == "" then return nil end
    local p = { cmdid = tostring(cmdid), src = tostring(src or "review"), n = 0 }
    for _, o in ipairs(steps) do
        p.n = p.n + 1
        p["v" .. p.n] = tostring(o.verb or ""):lower()
        if o.role then p["ro" .. p.n] = tostring(o.role):lower():sub(1, 20) end
    end
    pcall(function() AddUITriggeredEvent("ai_influence", "spend_request", p) end)
    log("SPEND request " .. p.cmdid .. " (" .. p.src .. "): " .. p.n .. " step(s) that spend reported up, not dispatched")
    return p
end
-- pure: the plan review's line on spending, from the kinds the player's own orders name ("supply,trade," from MD)
function AI_Influence.SpendReviewLine(spend)
    local ok = kindSet(spend)
    local names, verbs = {}, {}
    if ok.supply then names[#names + 1] = "SUPPLY"; verbs[#verbs + 1] = "resupply, rearm, a wing role \"supply\"" end
    if ok.trade then names[#names + 1] = "TRADE"; verbs[#verbs + 1] = "trade, autotrade, middleman, a wing role \"trade\"" end
    if ok.buy then names[#names + 1] = "BUYING"; verbs[#verbs + 1] = "buy" end
    if #names == 0 then
        return "\nYou never spend the commander's credits on your own authority: no buying, trading or resupplying he did not order."
            .. " If ships are short of supplies, report the need in \"say\" - you do not buy."
    end
    return "\nYOUR COMMANDER'S OWN ORDERS NAME " .. table.concat(names, " AND ") .. ": for the ships they cover you may also use "
        .. table.concat(verbs, "; ") .. ". Any other spending he did not order: report the need in \"say\" - you do not buy it."
end
-- SPEND A fixer (engine 9): a bare legacy "order" field that spends goes through the same hold as an order set. True = it was
-- held (the caller sends nothing more); false = his own line named it, the legacy path carries it as before.
function AI_Influence.LegacySpendHold(card, order, text, who)
    local v = tostring(order or ""):lower()
    if not SPEND_VERBS[v] or type(card) ~= "table" then return false end
    if not FLEET_VERBS[v] and AI_Influence.SpendNamed(text, SPEND_VERBS[v]) then return false end
    local out = AI_Influence.ConfirmGate(card, { n = 1, v1 = v }, text, who)
    if type(out) == "table" and ((tonumber(out.n) or 0) > 0 or (out.refuse and out.refuse ~= "")) then
        pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", out) end)
    end
    log("LEGACY order " .. v .. " sent through the order-set hold (" .. ((card.pendingConfirm and "held for his confirmation") or "his order") .. ") - " .. tostring(who))
    return true
end

-- the player's answer to "confirm?": "yes" | "no" | nil (nil = not an answer -> the held order is dropped)
local YES = { "yes", "confirm", "confirmed", "affirmative", "do it", "go ahead", "proceed", "carry on", "i'm sure",
              "i am sure", "make it so", "execute" }
local NO = { "no", "cancel", "belay", "abort", "don't", "do not", "stop", "negative", "hold off", "never mind", "wait",
             "not yet", "not now", "hold on", "hang on", "not", "never" }   -- #886 "Don't do it." read YES: the apostrophe became a space
function AI_Influence.ConfirmAnswer(text)
    local low = " " .. string.lower(tostring(text or "")):gsub("[%p]", " ") .. " "
    if AI_Influence.PhraseNorm then low = AI_Influence.PhraseNorm(text):gsub("[%.,%?]", " "):gsub("%s+", " ") end   -- contractions expanded first
    for _, k in ipairs(NO) do if low:find(" " .. k .. " ", 1, true) then return "no" end end
    for _, k in ipairs(YES) do if low:find(" " .. k .. " ", 1, true) then return "yes" end end
    return nil
end

-- a copy of the payload with every destructive step removed and the steps renumbered (same-turn re-emission)
function AI_Influence.StripDestructive(p)
    return AI_Influence.StripVerbs(p, DESTRUCTIVE)
end
-- the same for any set of verbs (SPEND A: a released spend step is not sent twice either)
-- FRIENDLY clause exclusions are root list families and must survive step extraction unchanged.
local function riskAux(base) return base == "attackbf" or base == "attackbi" end

function AI_Influence.StripVerbs(p, set)
    if type(p) ~= "table" then return p end
    local keep, out = {}, {}
    for k, v in pairs(p) do
        local base=type(k)=="string" and k:match("^(%a+)%d+$") or nil
        if (riskAux(base) or not base) and k ~= "n" then out[k] = v end
    end
    local n = tonumber(p.n) or 0
    for k = 1, n do
        if not set[tostring(p["v" .. k] or ""):lower()] then keep[#keep + 1] = k end
    end
    out.n = 0
    for _, k in ipairs(keep) do
        out.n = out.n + 1
        for key, val in pairs(p) do
            local base, idx = tostring(key):match("^(%a+)(%d+)$")
            if base and not riskAux(base) and tonumber(idx) == k then out[base .. out.n] = val end
        end
    end
    return out
end

-- the game clock (seconds); 0 outside the game
local function gameNow()
    local ok, t = pcall(function() return GetCurTime and GetCurTime() end)
    return (ok and tonumber(t)) or 0
end
-- SPEND A fixer (engine 4 / laws 5): a held order LAPSES - it is the answer to one question, not a standing purchase. 10 game
-- minutes; a hold from an earlier save (clock behind its stamp) or from before this rule (no stamp) lapses too.
AI_Influence.CONFIRM_TTL = 600
-- the keys a split spending hold leaves behind: they went out with the rest of his order this turn
local HELD_DROP = { "plantext", "refuse", "spend", "sps", "spt", "spb", "spnew", "done", "phase" }

-- RELIEF-1: the native refusal identifies the exact steps that may be reconsidered.
local function riskCopy(payload)
    local out = {}
    for key, value in pairs(payload) do
        if type(value) == "table" then out[key] = riskCopy(value) else out[key] = value end
    end
    return out
end

local function riskStep(payload, index)
    local out = { n = 1 }
    for key, value in pairs(payload) do
        local base, number = tostring(key):match("^(%a+)(%d+)$")
        if riskAux(base) then out[key] = value
        elseif base and tonumber(number) == index then
            out[base .. "1"] = value
        elseif not base and key ~= "n" then
            out[key] = value
        end
    end
    for _, key in ipairs(HELD_DROP) do out[key] = nil end
    return out
end

local function riskSignature(payload, index)
    local fields = {}
    for key, value in pairs(payload) do
        local base, number = tostring(key):match("^(%a+)(%d+)$")
        -- CODEX FRIENDLY-ATTACK-1: source-proof fields change on an insistence reply; physical target fields still bind.
        if base and base ~= "ri" and base ~= "attackfac" and base ~= "attackid"
            and base ~= "attackexplicit" and base ~= "attacknamed" and not riskAux(base) and tonumber(number) == index then
            local text = tostring(value)
            fields[#fields + 1] = base .. "=" .. #text .. ":" .. text
        end
    end
    table.sort(fields)
    return table.concat(fields, "|")
end

function AI_Influence.ConfirmRiskTurn(token)
    if AI_Influence._reliefSent then AI_Influence._reliefSent[token] = nil end
end

function AI_Influence.ConfirmRiskRemember(token, ctx, payload)
    if type(payload) ~= "table" or type(ctx) ~= "table" or ctx.courier
        or not payload.budgetTurn or (tonumber(payload.n) or 0) == 0
        or (payload.cmdid and payload.cmdid ~= "") then return end
    local seed = tostring(ctx.npc_seed or ctx.seed or "")
    local by = tostring(ctx.npc_shipid or "")
    if seed == "" or by == "" or token ~= "npc" .. seed:gsub("%-", "m") then return end
    local at = gameNow()
    local pending = AI_Influence._reliefSent or {}
    AI_Influence._reliefSent = pending
    for id, saved in pairs(pending) do
        if at < saved.t or at - saved.t > AI_Influence.CONFIRM_TTL then pending[id] = nil end
    end
    pending[token] = { payload = riskCopy(payload), by = by, seed = seed, t = at,
                       turn = tostring(payload.budgetTurn), offered = {} }
end

function AI_Influence.ConfirmRiskOffer(param)
    local fields = {}
    for key, value in tostring(param or ""):gmatch("([^=|]+)=([^|]*)") do fields[key] = value end
    local step = tonumber(fields.step)
    local seed = tostring(fields.seed or "")
    local token = "npc" .. seed:gsub("%-", "m")
    local saved = AI_Influence._reliefSent and AI_Influence._reliefSent[token]
    if not saved or not fields.key or not fields.key:match("^r%d+$") or saved.offered[fields.key]
        or saved.by ~= fields.by or saved.seed ~= seed or saved.turn ~= fields.turn
        or not step or step % 1 ~= 0 or step < 1 or step > (tonumber(saved.payload.n) or 0)
        or saved.payload["v" .. step] ~= fields.verb
        or not ({ attack = true, patrol = true, engage = true })[fields.verb] then return false end
    local at = gameNow()
    if at < saved.t or at - saved.t > AI_Influence.CONFIRM_TTL or not AI_Influence.WithCard then return false end
    saved.offered[fields.key] = true
    AI_Influence.WithCard(token, function(card)
        if type(card) ~= "table" or not AI_Influence._reliefSent
            or AI_Influence._reliefSent[token] ~= saved then return false end
        local current = gameNow()
        if current < saved.t or current - saved.t > AI_Influence.CONFIRM_TTL then return false end
        local held = card.pendingConfirm
        if held and (not held.risk or held.riskTurn ~= saved.turn) then return false end
        local first = not held
        if not held then
            local payload = riskStep(saved.payload, step)
            payload.n = 0
            for key in pairs(payload) do
                local base=tostring(key):match("^(%a+)%d+$")
                if base and not riskAux(base) then payload[key] = nil end
            end
            held = { payload = payload, risk = true, riskTurn = saved.turn,
                     riskKeys = {}, verbs = "", t = saved.t }
        end
        if held.riskKeys[fields.key] then return false end
        local one = riskStep(saved.payload, step)
        local p = held.payload
        local i = p.n + 1
        for key, value in pairs(one) do
            local base, number = tostring(key):match("^(%a+)(%d+)$")
            if base and not riskAux(base) and number == "1" then p[base .. i] = value end
        end
        p.n = i
        p["ri" .. p.n] = fields.key   -- CLAUDE RELIEF-1 710 (AGENT-WAYS): same key (p.n == i); the Forge links "<key>" .. p.n writers only
        held.riskKeys[fields.key] = true
        held.verbs = held.verbs == "" and fields.verb or (held.verbs .. ", " .. fields.verb)
        card.pendingConfirm = held
        -- CODEX RELIEF-HINT-710: one instruction per held set, below its own refusal.
        if first then
            local function currentConversation()
                local tm = rawget(_G, "X4_Terminal_Menu")
                local ctx = tm and tm.active and tm.currentContext
                local now = gameNow()
                return ctx and tostring(ctx.npc_seed or ctx.seed or "") == seed
                    and AI_Influence._reliefSent and AI_Influence._reliefSent[token] == saved
                    and card.pendingConfirm == held and now >= saved.t and now - saved.t <= AI_Influence.CONFIRM_TTL
            end
            if currentConversation() then
                local hint = 'This order was refused as too risky. To insist, say "Do it anyway" or "That is an order".'
                if AI_Influence.ChannelRecordLater then AI_Influence.ChannelRecordLater("[" .. hint .. "]", currentConversation) end
                pcall(function() AddUITriggeredEvent("ai_influence", "action", { type = "show_notification", message = hint }) end)
            end
        end
        return true
    end)
    return true
end

local function riskAnswer(text)
    if AI_Influence.ConfirmAnswer(text) == "no" then return "no" end
    local words = tostring(text or ""):lower():gsub("[%p]", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
    if words == "do it anyway" or words == "that is an order" then return "yes" end
    return nil
end

local function riskRepeats(card, payload)
    if not card._confirmedRisk then return payload end
    local out = riskStep(payload, 0)
    out.n = 0
    -- Retain this new turn's plan and other metadata while dropping only identical steps.
    for _, key in ipairs(HELD_DROP) do out[key] = payload[key] end
    for index = 1, tonumber(payload.n) or 0 do
        if not card._confirmedRisk[riskSignature(payload, index)] then
            local one = riskStep(payload, index)
            out.n = out.n + 1
            for key, value in pairs(one) do
                local base, number = tostring(key):match("^(%a+)(%d+)$")
                if base and not riskAux(base) and number == "1" then out[base .. out.n] = value end
            end
        end
    end
    return out
end

if RegisterEvent then RegisterEvent("AIChat.relief_offer", function(_, param) AI_Influence.ConfirmRiskOffer(param) end) end
-- END RELIEF-1 risk confirmation

-- pure: the answer to a held PURCHASE - only "confirm <verb>" for a verb it holds releases it; any NO word is "no". A bare
-- "yes" / "proceed" / "carry on" / "execute phase 2" does not pay (a payment on the table pays on an exact "yes", aic_menu.lua).
function AI_Influence.ConfirmSpendAnswer(text, verbs)
    if AI_Influence.ConfirmAnswer(text) == "no" then return "no" end
    local low = " " .. string.lower(tostring(text or "")):gsub("[^%w_]", " ") .. " "
    for _, v in ipairs(verbs or {}) do
        local w = tostring(v):lower():gsub("_", "[ _]")
        if low:find("%sconfirm%s+" .. w .. "%s") or low:find("%sconfirm%s+the%s+" .. w .. "%s") then return "yes" end
    end
    return nil
end

-- called just before a conversation order set is dispatched. Returns the payload to send now.
function AI_Influence.ConfirmGate(card, payload, text, who, ctx)
    if type(card) ~= "table" or type(payload) ~= "table" then return payload end
    payload = riskRepeats(card, payload)
    -- D12-b2 the set the player just answered about the fleet has gone out; the officer's same-turn re-emission of it is not sent twice
    if card._confirmedNow and card._confirmedSig and AI_Influence.ReformSig(payload) == card._confirmedSig then
        log("RE-FORM same-turn re-emission of the answered set dropped (already sent) - " .. tostring(who))
        return { n = 0 }
    end
    AI_Influence.SpendStamp(payload, text)   -- SPEND A: which kinds of spending the mission he gives in this line names
    if card._confirmedNow then
        -- the player just confirmed a held order this turn and it has gone out; a re-emission must not double it
        local again = {}
        if #AI_Influence.PayloadDestructive(payload) > 0 then for v in pairs(DESTRUCTIVE) do again[v] = true end end
        for _, v in ipairs(card._confirmedSpend or {}) do again[v] = true end   -- SPEND A: the spend steps he released
        -- SPEND A fixer: "confirm resupply" answers one question - it is not a standing word for his mission
        for _, v in ipairs(card._confirmedSpend or {}) do
            local k = SPEND_VERBS[v]
            if k == "supply" and payload.sps == 1 then payload.sps = 0 end
            if k == "trade" and payload.spt == 1 then payload.spt = 0 end
            if k == "buy" and payload.spb == 1 then payload.spb = 0 end
        end
        payload.spend = (payload.sps == 1 or payload.spt == 1 or payload.spb == 1) and 1 or 0
        local hit = {}
        for k = 1, tonumber(payload.n) or 0 do
            local v = tostring(payload["v" .. k] or ""):lower()
            if again[v] then hit[#hit + 1] = v end
        end
        if #hit > 0 then
            log("CONFIRM same-turn re-emission of " .. table.concat(hit, ", ") .. " stripped (already released)")
            payload = AI_Influence.StripVerbs(payload, again)
        end
    end
    -- SPEND A fixer: his word about spending reaches his officer's active mission even when this reply carries no plan (no
    -- Mandate_set runs then): MD On_spend_word applies the stamp to the mission as it stands
    if (payload.sps ~= 0 or payload.spt ~= 0 or payload.spb ~= 0) and not (payload.plantext and payload.plantext ~= "") then
        local w = { sps = payload.sps, spt = payload.spt, spb = payload.spb, spnew = 0, cship = payload.cship }
        pcall(function() AddUITriggeredEvent("ai_influence", "spend_word", w) end)
        log("SPEND word supply=" .. tostring(w.sps) .. " trade=" .. tostring(w.spt) .. " buy=" .. tostring(w.spb) .. " (no plan this turn) - " .. tostring(who))
    end
    local d = AI_Influence.PayloadDestructive(payload)
    local m = AI_Influence.PayloadUnnamedSpend(payload, text)   -- SPEND A: spending his line did not name waits for his press
    if #d == 0 and #m == 0 then return AI_Influence.ReformAsk(card, payload, who, ctx) end   -- D12-b2
    if #d == 0 then
        -- SPEND A fixer (engine 3 / laws 4): only the steps that spend wait for his press. The rest of his order and his plan go
        -- out NOW - one step the officer added never holds (or, unanswered, loses) the commander's whole order.
        local mset, rest = {}, {}
        for _, v in ipairs(m) do mset[v] = true end
        for k = 1, tonumber(payload.n) or 0 do
            local v = tostring(payload["v" .. k] or ""):lower()
            if not mset[v] then rest[v] = true end
        end
        local held = AI_Influence.StripVerbs(payload, rest)
        for _, key in ipairs(HELD_DROP) do held[key] = nil end
        local now = AI_Influence.StripVerbs(payload, mset)
        local verbs = table.concat(m, ", ")
        card.pendingConfirm = { payload = held, verbs = verbs, spend = m, ask = m, t = gameNow() }
        log("AIC AMBIGUOUS spending order held for confirmation (" .. verbs .. ") - " .. tostring(who) .. "; "
            .. tostring(now.n) .. " other step(s)" .. ((now.plantext and now.plantext ~= "") and " and his plan" or "") .. " sent now")
        log("AIC SPEND held " .. verbs .. " - the commander's line did not name it; waits for his confirmation")
        local note = "awaiting your confirmation to " .. verbs .. " (it spends your credits) - say \"confirm " .. m[1]
            .. "\" to proceed, or \"cancel\""
        now.refuse = (now.refuse and now.refuse ~= "") and (tostring(now.refuse) .. "; " .. note) or note
        return now
    end
    -- a destructive step: the whole set is held as built (SPEC-370 rule 3), any spending in it with it
    local kind = (#m > 0) and "destructive and spending" or "destructive"
    for _, v in ipairs(m) do d[#d + 1] = v end
    local held = {}
    for k, v in pairs(payload) do held[k] = v end
    card.pendingConfirm = { payload = held, verbs = table.concat(d, ", "), spend = AI_Influence.PayloadSpend(held),
                            ask = (#m > 0) and m or nil, t = gameNow() }
    log("AIC AMBIGUOUS " .. kind .. " order held for confirmation (" .. card.pendingConfirm.verbs .. ") - " .. tostring(who))
    if #m > 0 then log("AIC SPEND held " .. table.concat(m, ", ") .. " - the commander's line did not name it; waits for his confirmation") end
    -- #544b NOT a bare "yes": with a payment on the table, an exact "yes"/"confirm"/"do it" PAYS it (aic_menu.lua). Live, the
    -- disband test raised a 240,000 Cr proposal in the same turn - following "say yes" would have paid it.
    return { n = 0, refuse = "awaiting your confirmation to " .. card.pendingConfirm.verbs
        .. ((#m > 0) and " (it spends your credits)" or "")
        .. " - say \"confirm " .. ((#m > 0) and m[1] or d[1]) .. "\" to proceed, or \"cancel\"" }
end

-- called at the start of the player's next turn with this officer
function AI_Influence.ConfirmResolve(card, text, who, ctx, turn)
    if type(card) ~= "table" then return nil end
    card._confirmedNow = nil
    card._confirmedSpend = nil
    card._confirmedRisk = nil
    if not card.pendingConfirm then return nil end
    local held = card.pendingConfirm
    card.pendingConfirm = nil
    local now, t = gameNow(), tonumber(held.t)
    if not t or now < t or now - t > (tonumber(AI_Influence.CONFIRM_TTL) or 600) then
        log("NOT confirmed (lapsed: held at " .. tostring(held.t) .. ", now " .. tostring(now) .. ") - held order dropped ("
            .. tostring(held.verbs) .. ") - " .. tostring(who))
        return "lapsed"
    end
    local wholeWing = held.payload and held.payload.wingall == 1
    if wholeWing then
        if AI_Influence.SQUADRON_ORDERS == false or type(ctx) ~= "table"
            or type(turn) ~= "string" or turn == "" or #turn > 128
            or not AI_Influence.AuthChainPayload then return "failed" end
        local seed = tostring(ctx.seed or ctx.npc_seed or "")
        if seed == "" or (held.payload.chseed and held.payload.chseed ~= seed) then return "failed" end
        AI_Influence.AuthChainPayload(held.payload, ctx, true)
        held.payload.budgetTurn = turn
    end
    if held.risk then
        local answer = riskAnswer(text)
        if answer == "yes" then
            if ctx ~= nil then
                if type(ctx) ~= "table" or type(turn) ~= "string" or turn == "" or #turn > 128 then return "failed" end
                held.payload.budgetTurn = turn
            end
            held.payload.riskconfirmed = 1
            card._confirmedRisk = {}
            for index = 1, tonumber(held.payload.n) or 0 do
                card._confirmedRisk[riskSignature(held.payload, index)] = true
            end
            local sent = pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", held.payload) end)
            if not sent then card._confirmedRisk = nil; return "failed" end
            if ctx then ctx._ordersOut = true end
            card._confirmedNow = true
            log("RISK confirmed by the Commander - native scope will be checked again (" .. tostring(held.verbs) .. ")")
            return "yes"
        end
        log("RISK not confirmed - held orders dropped (" .. tostring(held.verbs) .. ")")
        return answer or "dropped"
    end
    -- D12-b2 the question was about the fleet, not the order: yes sends it re-formed, "keep the fleet" sends it as it is
    if held.reform then
        local ans = AI_Influence.ReformAnswer(text)
        if ans then
            held.payload.rfok = (ans == "yes") and 1 or 0
            card._confirmedNow = true
            card._confirmedSig = AI_Influence.ReformSig(held.payload)
            local sent = pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", held.payload) end)
            if wholeWing then
                if not sent then card._confirmedNow, card._confirmedSig = nil, nil; return "failed" end
                ctx._ordersOut = true
            end
            log("RE-FORM " .. ((ans == "yes") and "CONFIRMED - the order goes and " or "DECLINED - the order goes and ")
                .. tostring(held.reform) .. ((ans == "yes") and " leave(s) the other fleet" or " stay(s) in it") .. " - " .. tostring(who))
            return (ans == "yes") and "yes" or "kept"
        end
        log("NOT answered - held order dropped (the fleet question about " .. tostring(held.reform) .. ") - " .. tostring(who))
        return "dropped"
    end
    local a
    if type(held.ask) == "table" and #held.ask > 0 then
        a = AI_Influence.ConfirmSpendAnswer(text, held.ask)   -- a purchase: only "confirm <verb>"
    else
        a = AI_Influence.ConfirmAnswer(text)
    end
    if a == "yes" then
        card._confirmedNow = true
        card._confirmedSpend = held.spend   -- SPEND A
        pcall(function() AddUITriggeredEvent("ai_influence", "player_orders", held.payload) end)
        log("CONFIRMED by the player - held order released (" .. tostring(held.verbs) .. ") - " .. tostring(who))
        return "yes"
    end
    log("NOT confirmed (" .. tostring(a or "no answer") .. ") - held order dropped (" .. tostring(held.verbs) .. ") - " .. tostring(who))
    return a or "dropped"
end

-- ============================================================================================================================
-- D12-b2 ASK EACH TIME (Ken 2026-10-29 RULED D12, DEC-44: "re-form as part of the order; ASK EACH TIME and NEVER selectable").
-- SETTINGS MILITARY > ORDERS "Officers re-form fleets for an order" = ASK EACH TIME (MD Toggles.$reform 2): a conversation order
-- set that would take a ship out of its current vanilla fleet - an explicitly tasked own-wing craft, chain ship or own ship - is
-- held like a destructive one, and the player's next line decides: "confirm re-form" sends it with rfok=1 (MD re-forms), "keep the
-- fleet" sends rfok=0 (assignments stay; an independent own-wing task is refused), anything else drops it. The fleets come from the
-- corps census (field 21, the ship's vanilla commander). MD keeps its own guards (the ship you fly, ships you tasked yourself).
local NOT_ORDERS = { delegate = true, relieve = true, formation = true, rename = true, callsign = true,
    form_up = true, wing = true, disband = true, release = true, dismiss = true, adjust = true }
-- pure: the steps of a payload, as a signature (the same set re-emitted in the same turn)
function AI_Influence.ReformSig(p)
    if type(p) ~= "table" then return "" end
    local s = {}
    for k = 1, tonumber(p.n) or 0 do s[#s + 1] = tostring(p["v" .. k] or "") .. ">" .. tostring(p["h" .. k] or "") end
    return table.concat(s, "|")
end
-- pure: the explicitly tasked ships this payload would take out of their current fleets.
-- under = AuthChainUnder entries ({ id, ship, vcmd }); own = the speaker's own ship { id, ship, vcmd } or nil; sid = his ship's idcode
function AI_Influence.ReformAskShips(p, under, own, sid)
    local out, seen, byId = {}, {}, {}
    if type(p) ~= "table" then return out end
    for _, o in ipairs(under or {}) do if o.id and o.id ~= "" then byId[tostring(o.id)] = o end end
    sid = tostring(sid or (own and own.id) or "")
    local function add(s, explicit)
        if not s then return end
        local id, vc = tostring(s.id), tostring(s.vcmd or "")
        if (vc ~= sid or explicit) and vc ~= "" and vc ~= id and not seen[id] then
            seen[id] = true
            out[#out + 1] = { id = id, ship = tostring(s.ship or ""), vcmd = vc }
        end
    end
    if p.wingall == 1 then
        for k = 1, tonumber(p.chn) or 0 do
            add(byId[tostring(p["chi" .. k] or "")], false)
        end
        return out
    end
    for k = 1, tonumber(p.n) or 0 do
        local v = tostring(p["v" .. k] or ""):lower()
        local h = tostring(p["h" .. k] or "")
        if v ~= "" and not NOT_ORDERS[v] then
            local s = byId[h]
            if not s and own and (h == "" or h == "self" or h == own.id or h == own.ship or h == (own.id .. " " .. own.ship)) then s = own end
            add(s, tonumber(p["ow" .. k]) == 1)
        end
    end
    return out
end
-- pure: the answer to the fleet question -> "yes" / "no" / nil (no answer)
function AI_Influence.ReformAnswer(text)
    local low = " " .. string.lower(tostring(text or "")):gsub("[%p]", " "):gsub("%s+", " ") .. " "
    if low:find(" keep the fleet ", 1, true) or low:find(" keep fleet ", 1, true) or low:find(" keep it ", 1, true)
       or low:find(" keep them ", 1, true) or low:find(" keep her ", 1, true) then return "no" end
    if low:find(" confirm re form ", 1, true) or low:find(" confirm reform ", 1, true) then return "yes" end
    return AI_Influence.ConfirmAnswer(text)
end
-- the hold (called by ConfirmGate for a set nothing else holds) -> the payload to send now
function AI_Influence.ReformAsk(card, payload, who, ctx)
    local A = AI_Influence
    -- OWN-WING D12: accepting a risk or purchase is not consent to change a fleet.
    if tonumber(A.MD_TUNE and A.MD_TUNE.reform) ~= 2 or type(card) ~= "table"
        or (ctx and tostring(ctx.npc_owned or "") == "0") then return payload end
    local under = (A.AuthChainUnder and ctx) and A.AuthChainUnder(ctx) or {}
    local own
    local tok = (A.ResolveNpcToken and ctx) and A.ResolveNpcToken(ctx) or nil
    for _, o in ipairs(A._corpsOfficersAll or {}) do
        if tok and tostring(o.token) == tostring(tok) then
            own = { id = tostring(o.id or ""), ship = tostring(o.ship or ""), vcmd = tostring(o.vcmd or "") }
        end
    end
    -- Real ordinary wing/NCM pilots are on the unfiltered census, even without officer billets.
    -- Only this speaker's actual wing is added; unrelated census entries do not grant command.
    local sid = own and own.id or tostring(ctx and ctx.npc_shipid or "")
    local candidates, seen = {}, {}
    for _, o in ipairs(under) do candidates[#candidates + 1] = o; seen[tostring(o.id)] = true end
    if sid ~= "" then
        for _, o in ipairs(A._corpsOfficersAll or {}) do
            local id = tostring(o.id or "")
            if id ~= "" and id ~= sid and tostring(o.vcmd or "") == sid and not seen[id] then
                candidates[#candidates + 1] = { id = id, ship = tostring(o.ship or ""), vcmd = sid }
                seen[id] = true
            end
        end
    end
    local ships = A.ReformAskShips(payload, candidates, own, sid)
    if #ships == 0 then return payload end
    local held = {}
    for k, v in pairs(payload) do held[k] = v end
    local names = {}
    for _, s in ipairs(ships) do names[#names + 1] = s.ship .. " " .. s.id end
    card.pendingConfirm = { payload = held, verbs = "re-form", reform = table.concat(names, ", "), t = gameNow() }
    log("AIC AMBIGUOUS fleet question held for the player (" .. card.pendingConfirm.reform .. ") - " .. tostring(who))
    return { n = 0, refuse = "awaiting your word: " .. card.pendingConfirm.reform .. ((#ships > 1) and " fly in their current fleets" or " flies in its current fleet")
        .. " - say \"confirm re-form\" to take " .. ((#ships > 1) and "them" or "it")
        .. " out for this order, or \"keep the fleet\" to leave the current fleet assignments unchanged" }
end

log("aic_confirm.lua loaded")
