-- aic_errand.lua - THE DELIVERY ERRAND (BL-PORT-1 slice 2a part 1; ledger DEC-179, plan on the BL-PORT-1 page; THE QUEUE row 3)
--
-- Before this, a station manager's request (aic_reachout.lua, 594) was an open question: "could you supply 18,390 Microchips?" -
-- no size a player can meet, no time, no promise, no verdict. An errand is that request with a shape:
--   the ask     an amount (the open order, capped by "Largest errand" at the order's price) and a time: the manager chooses the
--               hours, 1 to 6, the code clamps; her message always ends with one plain terms line from the clamped numbers
--   the taking  by word, in a conversation with that manager: her side marks it and the commander's own line must agree
--   the score   every real sale of that ware there by a ship of the commander's (md Supply_trade - the engine's completed trade)
--   the verdict spoken once by the manager: all of it in time / a part / nothing. Kept in full counts at that station (the
--               existing kept record). Nothing invented: the dock paid the market price.
--   the top-up  (part 2, 656) she may promise 0 to 25 percent on top of what the dock pays, chosen by her inside the setting
--               and never more than her realm's treasury can bear. Kept in full, it becomes a debt in the contracts ledger
--               (md Supply_pay kind=errand -> Contract_pay, Codex's half): paid from real funds as they are there, each
--               payment booked here once by its id and acknowledged; what cannot be paid yet stays owed.
-- An errand never taken lapses with the request. No button decides anything.
-- SETTINGS > ECONOMIC > CONTRACTS: "Station managers offer errands" ON* / OFF (OFF: plain requests, as before 649);
--   "Errands you can hold at once" 1 / 3* / 5; "Largest errand" SMALL / MEDIUM* / LARGE;
--   "Top-up for an errand kept" NONE / UP TO 10% / UP TO 25%* (a top-up already owed is still paid).
-- Consumers: the player (the offer, the verdict, POWER > TRADE > REQUESTS TO YOU), the manager's side of a conversation
-- (the record line in her briefing), a later supply pitch there (the kept record). Model calls: none new - the offer rides on
-- the request's voice call, the taking on a normal conversation turn, the verdict on the thanks call.
-- The record is aic_reachout.lua's own (state.asks[station].err); this file keeps no store. ASCII only.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][ERRAND] " .. tostring(m)) end end
local function s(x) return tostring(x == nil and "" or x) end
local function num(x) return tonumber(x) or 0 end
local function grouped(v) return (A.ReachGrouped and A.ReachGrouped(v)) or s(v) end
local function now() return (A.GameSeconds and A.GameSeconds()) or 0 end

A.ERRAND = A.ERRAND or {}
if A.ERRAND.on == nil then A.ERRAND.on = true end     -- e_errands
if A.ERRAND.max == nil then A.ERRAND.max = 3 end      -- e_errandMax: 1 / 3* / 5
if A.ERRAND.size == nil then A.ERRAND.size = 2 end    -- e_errandSize: 1 SMALL / 2 MEDIUM* / 3 LARGE
if A.ERRAND.top == nil then A.ERRAND.top = 25 end     -- e_errandTop: 0 NONE / 10 / 25* (the most a manager may promise, percent)
-- cap = credits of goods (at the order's price) by size; minH / maxH = the hours a manager may give
A.ERRAND_K = { cap = { 250000, 1000000, 5000000 }, minH = 1, maxH = 6, topMax = 25, topStep = 5, resendS = 120 }
local K = A.ERRAND_K
A.VOICE_FAMILY = A.VOICE_FAMILY or {}
A.VOICE_FAMILY.errand = A.VOICE_FAMILY.errand or { tier = "person", cat = "conv" }

-- ---------------------------------------------------------------- pure
function A.ErrandCap(size) return K.cap[math.floor(tonumber(size) or 2)] or K.cap[2] end
local function askH() return (A.REACH_K and tonumber(A.REACH_K.askH)) or 12 end

-- errands the commander has taken that are not yet judged
function A.ErrandHeld(state)
    local n = 0
    for _, a in pairs(type(state) == "table" and type(state.asks) == "table" and state.asks or {}) do
        if type(a) == "table" and type(a.err) == "table" and a.err.st == "taken" then n = n + 1 end
    end
    return n
end
-- the hours a manager gave, inside the bounds (anything unreadable -> the default)
function A.ErrandHours(v, default)
    local h = tonumber(v)
    if not h then h = tonumber(s(v):match("%d+")) end
    h = math.floor(h or tonumber(default) or 3)
    if h < K.minH then h = K.minH end
    if h > K.maxH then h = K.maxH end
    return h
end
-- the errand a manager may offer with this request -> { amt, hours } | nil, why
function A.ErrandShape(p, state, on, max, size)
    if on == false then return nil, "errands are off (the setting)" end
    if type(p) ~= "table" then return nil, "no request" end
    if A.ErrandHeld(state) >= math.max(1, math.floor(tonumber(max) or 3)) then return nil, "you hold as many errands as the setting allows" end
    local price, amt = num(p.price), math.floor(num(p.amt))
    if price <= 0 or amt <= 0 then return nil, "the order has no size or price" end
    local cap = A.ErrandCap(size)
    local n = math.min(amt, math.floor(cap / price))
    if n < 1 then return nil, "one unit is worth more than the largest errand" end
    local share = (n * price) / cap
    return { amt = n, hours = (share <= 0.25) and 2 or ((share <= 0.6) and 4 or 6) }
end
-- ---- part 2 (656): the realm's top-up for an errand kept in full
-- 657 (live 656: she wrote "within the next 2 hours ... a 10% top-up" and left both JSON fields out - the record said 6 hours
-- and nothing on top): what she SAID is read when a field is missing. -> hours | nil, percent | nil (figures or plain words)
local WORDN = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, ten = 10, fifteen = 15, twenty = 20, ["twenty-five"] = 25,
                ["twenty five"] = 25, an = 1, a = 1 }
function A.ErrandSaid(message)
    local t = " " .. s(message):lower():gsub("[%c]", " ") .. " "
    local h = tonumber(t:match("(%d+)%s*%-?%s*hours?%f[%A]")) or WORDN[t:match("%f[%a]([%a]+)%s+hours?%f[%A]") or ""]
    local p = tonumber(t:match("(%d+)%s*%%")) or tonumber(t:match("(%d+)%s*per%s?cent"))
        or WORDN[t:match("%f[%a](twenty[%- ]five)%s+per%s?cent") or t:match("%f[%a]([%a]+)%s+per%s?cent") or ""]
    return h, p
end
-- the ceiling for this offer: the setting, in steps of 5, and never more than the realm can bear (can(credits) -> true | false)
function A.ErrandTopCeil(setting, worth, can)
    local c = math.min(K.topMax, math.floor(num(setting)))
    c = c - (c % K.topStep)
    while c >= K.topStep do
        if type(can) ~= "function" or can(math.floor(num(worth) * c / 100)) == true then return c end
        c = c - K.topStep
    end
    return 0
end
-- her choice, inside the ceiling; anything unreadable is 0 (nothing is promised that she did not say)
function A.ErrandTopPct(v, ceil)
    local p = tonumber(v)
    if not p and v ~= nil then p = tonumber(s(v):match("%d+")) end
    p = math.floor(num(p))
    ceil = math.floor(num(ceil))
    if p > ceil then p = ceil end
    if p < 0 then p = 0 end
    return p - (p % K.topStep)
end
-- "0, 5 or 10 percent" - the choices she is given
function A.ErrandTopWords(ceil)
    local t = {}
    for p = 0, math.floor(num(ceil)), K.topStep do t[#t + 1] = tostring(p) end
    if #t < 2 then return "" end
    return table.concat(t, ", ", 1, #t - 1) .. " or " .. t[#t] .. " percent"
end
-- what the realm owes for an errand kept in full: her percent of what the dock really paid for the amount she asked for
function A.ErrandTopDue(a)
    local e = type(a) == "table" and a.err or nil
    if type(e) ~= "table" or num(e.top) <= 0 or num(a.got) <= 0 then return 0 end
    local base = num(a.paid) * math.min(1, num(e.amt) / num(a.got))
    return math.floor(base * num(e.top) / 100)
end
local function realmOf(a)
    local n = (A.FactionName and s(A.FactionName(a.fac))) or ""
    return (n ~= "") and n or "their realm"
end
-- what the manager speaks from -> title, body (every clause is the engine's, or a bound she may choose inside)
function A.ErrandFacts(p, e, facName)
    facName = s(facName)
    return "An errand from " .. s(p.sname),
        "The station " .. s(p.sname) .. ((facName ~= "") and (" (" .. facName .. ")") or "") .. " in " .. s(p.sector)
        .. " has an open order for " .. grouped(p.amt) .. " " .. s(p.ware) .. " at about " .. grouped(p.price) .. " Cr each."
        .. " The Commander is in the sector."
        .. " You are asking the Commander to bring " .. grouped(e.amt) .. " " .. s(p.ware) .. " to your station."
        .. " You may give the Commander 1, 2, 3, 4, 5 or 6 hours to do it, counted from the moment they say they will."
        .. ((num(e.topMax) >= K.topStep) and (" If all of it comes in time, your realm's treasury may add a top-up on what the dock pays: "
            .. A.ErrandTopWords(e.topMax) .. ".") or "")
end
A.ERRAND_BRIEF = "You manage this station. It has the open buy order stated in the facts, and the commander is in your sector right now."
    .. " In two or three sentences, as your people speak, ask the commander to bring the amount stated, and say how many hours you"
    .. " give them: choose the hours yourself from those allowed, by how badly your station needs it. Promise nothing beyond the"
    .. " market price: no reward, no threat. In your JSON also add \"hours\": the number of hours you chose."
-- the same, when a top-up is hers to offer
A.ERRAND_BRIEF_TOP = "You manage this station. It has the open buy order stated in the facts, and the commander is in your sector right now."
    .. " In two or three sentences, as your people speak, ask the commander to bring the amount stated, and say how many hours you"
    .. " give them: choose the hours yourself from those allowed, by how badly your station needs it. Beyond the market price you may"
    .. " promise only the top-up the facts allow, paid by your realm if all of it comes in time: choose the percent yourself from those"
    .. " allowed, by how badly your station needs it - none at all is a fair answer - and if it is more than none, say it. No other"
    .. " reward, no threat. In your JSON also add \"hours\": the number of hours you chose, and \"top\": the percent you chose."
-- the request goes on record as an errand (the request's own record carries it)
function A.ErrandNote(a, e, nowS)
    if type(a) ~= "table" or type(e) ~= "table" then return nil end
    a.err = { amt = math.floor(num(e.amt)), hours = A.ErrandHours(e.hours, 3), st = "offered", t = tonumber(nowS) or 0, top = 0, topMax = 0 }
    return a.err
end
-- the one plain line under her message: the terms as the game holds them
function A.ErrandTermsLine(a)
    local e = type(a) == "table" and a.err or nil
    if type(e) ~= "table" then return "" end
    return "The errand: " .. grouped(e.amt) .. " " .. s(a.ware) .. " delivered to " .. s(a.sname) .. " within " .. e.hours
        .. ((e.hours == 1) and " hour" or " hours") .. " of your word."
        .. ((num(e.top) > 0) and (" Kept in full, " .. realmOf(a) .. " adds " .. e.top .. "% on top of what the dock pays.") or "")
        .. " Hail " .. ((s(a.mgr) ~= "") and s(a.mgr) or "the manager")
        .. " and say you will bring them to take it."
end
-- does the commander's own line say they will bring it? (the taking is by word: her mark alone signs nothing)
local YES = { "i will bring", "i'll bring", "we will bring", "we'll bring", "i will deliver", "i'll deliver", "we will deliver", "we'll deliver",
              "i will supply", "i'll supply", "you will have", "you'll have", "you shall have", "consider it done", "i accept", "i take the errand",
              "i'll take the errand", "i will take the errand", "agreed", "it's a deal", "it is a deal", "you have my word", "count on it",
              "i will get", "i'll get", "i'll have", "i will have", "i'll send", "i will send", "we'll send" }
local NO = { " not ", "n't", "cannot", " no ", " never ", " if ", " maybe", "perhaps", " might ", "?" }
function A.ErrandAgrees(said)
    local low = " " .. s(said):lower() .. " "
    for _, w in ipairs(NO) do if low:find(w, 1, true) then return false end end
    for _, w in ipairs(YES) do if low:find(w, 1, true) then return true end end
    return false
end
-- may this errand be taken on this turn? -> true | false, why
function A.ErrandTakeOk(a, flagged, said, nowS, on, max, state)
    local e = type(a) == "table" and a.err or nil
    if type(e) ~= "table" or e.st ~= "offered" then return false, "no errand is on offer at this station" end
    if on == false then return false, "errands are off (the setting)" end
    if num(nowS) - num(a.t) > askH() * 3600 then return false, "the errand has lapsed" end
    if A.ErrandHeld(state) >= math.max(1, math.floor(tonumber(max) or 3)) then return false, "you hold as many errands as the setting allows" end
    if not A.ErrandAgrees(said) then return false, "your own line did not say you would bring it" end
    if not flagged then return false, "the manager did not take it as your word" end
    return true
end
function A.ErrandTake(a, nowS)
    local e = a.err
    e.st, e.takenT, e.due = "taken", num(nowS), num(nowS) + e.hours * 3600
    return e
end
-- "2 h 10 min" / "25 min" / "under a minute"
local function span(sec)
    sec = math.max(0, math.floor(num(sec)))
    if sec < 60 then return "under a minute" end
    local h, m = math.floor(sec / 3600), math.floor((sec % 3600) / 60)
    if h <= 0 then return m .. " min" end
    return h .. " h" .. ((m > 0) and (" " .. m .. " min") or "")
end
A.ErrandSpan = span
-- what the manager has on record about the errand, for her side of a conversation -> " THE ERRAND ..." | ""
-- 650 (live 649: asked "how many, and how long?", the manager quoted her whole open order "within 24 hours"; the replay of that
-- exact turn was 0 of 4 right as sent and 4 of 4 with this block): while an errand is on offer or taken it IS what was asked of
-- the commander, so it leads the record, and the open order is named only as the larger thing that was NOT asked of them.
-- nil for any other state: the request's own line stands and ErrandRecordLine follows it.
function A.ErrandRecordBlock(a, nowS, ago, before)
    local e = type(a) == "table" and a.err or nil
    if type(e) ~= "table" or (e.st ~= "offered" and e.st ~= "taken") then return nil end
    nowS = num(nowS)
    if e.st == "offered" and nowS - num(a.t) > askH() * 3600 then return nil end
    local what = grouped(e.amt) .. " " .. s(a.ware)
    local hrs = e.hours .. ((e.hours == 1) and " hour" or " hours")
    local larger = (num(a.amt) > num(e.amt)) and (" Your station's open order is larger (" .. grouped(a.amt) .. " " .. s(a.ware)
        .. "), but you did not ask the commander for all of it.") or ""
    local terms = "to bring " .. what .. " to your station within " .. hrs .. " of their word, paid at the market price, about "
        .. grouped(a.price) .. " Cr each."
    local topped = num(e.top) > 0
    if topped then
        terms = terms .. " You also promised that your realm adds " .. e.top .. " percent on top of what the dock pays if all of it comes"
            .. " in time; nothing else is promised."
    end
    if e.st == "offered" then
        return " WHAT YOU HAVE ASKED OF THE COMMANDER (your station's record" .. ((s(ago) ~= "") and (", " .. s(ago)) or "") .. "): " .. terms
            .. " That is the whole of what you asked of them: " .. grouped(e.amt) .. ", and " .. hrs .. "." .. larger
            .. " If they ask how many you want from them or how long they have, the answer is " .. grouped(e.amt) .. " and " .. hrs
            .. ": name no other amount and no other deadline." .. s(before)
            .. " They have not taken it yet. If, in the line you are answering now, the commander plainly says they will bring it, say"
            .. " that you count on it and add \"errand\":\"taken\" to your JSON. If they have not said so, do not add it, and promise"
            .. (topped and " nothing beyond the market price and that top-up." or " nothing beyond the market price.")
    end
    return " WHAT THE COMMANDER HAS TAKEN ON FOR YOU (your station's record): " .. terms .. " They gave their word: "
        .. span(num(e.due) - nowS) .. " left of the " .. hrs .. ". Delivered so far: " .. grouped(num(a.got)) .. " of " .. grouped(e.amt) .. "."
        .. " That is the whole of what you asked of them: " .. grouped(e.amt) .. ", within those " .. hrs .. "." .. larger
        .. " If they ask how many you want from them or how long they have, the answer is " .. grouped(e.amt) .. " in all ("
        .. grouped(num(a.got)) .. " delivered so far) and " .. span(num(e.due) - nowS) .. " left: name no other amount and no other deadline."
        .. s(before)
end
function A.ErrandRecordLine(a, nowS)
    local e = type(a) == "table" and a.err or nil
    if type(e) ~= "table" then return "" end
    nowS = num(nowS)
    local what = grouped(e.amt) .. " " .. s(a.ware)
    if e.st == "offered" then
        if nowS - num(a.t) > askH() * 3600 then return "" end
        return " THE ERRAND YOU OFFERED (your station's record): you asked the commander to bring " .. what .. " to your station within "
            .. e.hours .. ((e.hours == 1) and " hour" or " hours") .. " of their word. They have not taken it yet. If, in the line you are"
            .. " answering now, the commander plainly says they will bring it, say that you count on it and add \"errand\":\"taken\" to your"
            .. " JSON. If they have not said so, do not add it, and promise nothing beyond the market price."
    elseif e.st == "taken" then
        return " THE ERRAND THE COMMANDER TOOK (your station's record): " .. what .. " for your station, " .. span(num(e.due) - nowS)
            .. " left of the " .. e.hours .. ((e.hours == 1) and " hour" or " hours") .. " you gave. Delivered so far: " .. grouped(num(a.got)) .. "."
    elseif e.st == "full" then
        return " THE ERRAND (your station's record): the commander took it and brought all " .. what .. " in time. You said so to them."
            .. ((num(e.topDue) > 0) and (" For it your realm owed them the top-up you promised, " .. grouped(e.topDue) .. " Cr; "
                .. ((num(e.topGot) >= num(e.topDue)) and "all of it has reached them."
                    or ((num(e.topGot) > 0) and (grouped(e.topGot) .. " Cr of it has reached them so far; the rest is still owed.")
                        or "none of it has reached them yet; it is still owed."))) or "")
    elseif e.st == "part" then
        return " THE ERRAND (your station's record): the commander took it and brought " .. grouped(num(a.got)) .. " of the " .. what
            .. " in the time you gave. You said so to them."
    elseif e.st == "none" then
        return " THE ERRAND (your station's record): the commander took it and brought nothing in the time you gave. You said so to them."
    end
    return ""
end
-- whose verdict is due -> station, request, kind ("full" at once; "part" / "none" when the time is up). The earliest due first.
function A.ErrandDue(state, nowS)
    local best, bestStn, bestKind
    nowS = num(nowS)
    for stn, a in pairs(type(state) == "table" and type(state.asks) == "table" and state.asks or {}) do
        local e = type(a) == "table" and a.err or nil
        if type(e) == "table" and e.st == "taken" then
            local got = num(a.got)
            local kind = (got >= num(e.amt)) and "full" or ((nowS >= num(e.due)) and ((got > 0) and "part" or "none") or nil)
            if kind and (not best or num(e.due) < num(best.err.due) or (num(e.due) == num(best.err.due) and s(stn) < s(bestStn))) then
                best, bestStn, bestKind = a, stn, kind
            end
        end
    end
    return bestStn, best, bestKind
end
local function carrier(a)
    if a.ships then return "the Commander's ships" end
    if s(a.ship) ~= "" then return "the Commander's ship " .. s(a.ship) end
    return "a ship of the Commander's"
end
-- what the manager gives the verdict from -> title, body
function A.ErrandVerdictFacts(a, kind, facName)
    local e = a.err
    facName = s(facName)
    local head = "The station " .. s(a.sname) .. ((facName ~= "") and (" (" .. facName .. ")") or "") .. " in " .. s(a.sector)
        .. " asked the Commander to bring " .. grouped(e.amt) .. " " .. s(a.ware) .. " within " .. e.hours
        .. ((e.hours == 1) and " hour" or " hours") .. ". The Commander said they would."
    if kind == "full" then
        return "The errand is kept - " .. s(a.sname), head .. " In that time " .. carrier(a) .. " delivered " .. grouped(num(a.got)) .. " "
            .. s(a.ware) .. " there, paid at the market price: " .. grouped(num(a.paid)) .. " Cr in all. That is all of it."
            .. ((num(e.topDue) > 0) and (" For an errand kept in full your realm owes the Commander the top-up you promised: " .. e.top
                .. " percent, " .. grouped(e.topDue) .. " Cr, which its treasury pays as it can.") or "")
    elseif kind == "part" then
        return "The errand, in part - " .. s(a.sname), head .. " In that time " .. carrier(a) .. " delivered " .. grouped(num(a.got)) .. " of the "
            .. grouped(e.amt) .. " " .. s(a.ware) .. ", paid at the market price: " .. grouped(num(a.paid)) .. " Cr in all. The time is up."
            .. ((num(e.top) > 0) and " The top-up you promised was for all of it in time, so none is owed." or "")
    end
    return "The errand was not kept - " .. s(a.sname), head .. " The time is up and no ship of the Commander's has delivered any of it."
        .. ((num(e.top) > 0) and " The top-up you promised was for all of it in time, so none is owed." or "")
end
A.ERRAND_VERDICT_BRIEF = {
    full = "You manage this station. The commander gave their word to bring what the facts state and kept it in full, in time. In one or two"
        .. " sentences, as your people speak, thank them and say it will be remembered at your station. State nothing beyond the facts:"
        .. " no reward, no new request.",
    fullTop = "You manage this station. The commander gave their word to bring what the facts state and kept it in full, in time. In two or"
        .. " three sentences, as your people speak, thank them, say it will be remembered at your station, and say that the top-up stated in"
        .. " the facts is owed to them and that your realm's treasury pays it as it can. State nothing beyond the facts: no other reward,"
        .. " no new request.",
    part = "You manage this station. The commander gave their word to bring what the facts state; only a part came in the time you gave."
        .. " In one or two sentences, as your people speak, say plainly how much came and that the rest did not. No scorn and no penalty:"
        .. " they were paid for what they brought. State nothing beyond the facts.",
    none = "You manage this station. The commander gave their word to bring what the facts state and nothing came in the time you gave."
        .. " In one or two sentences, as your people speak, tell them so plainly: you had counted on it. No threat and no penalty beyond"
        .. " your own disappointment. State nothing beyond the facts.",
}
-- kept in full with a top-up promised: the debt goes on record under a reference of its own, before the verdict is spoken.
-- The reference is the game second of the taking, made unique against every reference already on record (658, Codex's review:
-- two errands taken in one game second - the clock stands still while the game is paused - both became E<second>, and the
-- second debt overwrote the first): E<second>, then E<second>n2, n3 ... It needs no counter that a lost record could reset,
-- and a reference once given is never given again while its record stands. -> ref | nil
function A.ErrandTopNote(state, stn, a, kind, nowS)
    local e = type(a) == "table" and a.err or nil
    if kind ~= "full" or type(e) ~= "table" or type(state) ~= "table" or s(e.ref) ~= "" then return nil end
    local due = A.ErrandTopDue(a)
    if due <= 0 then return nil end
    state.tops = type(state.tops) == "table" and state.tops or {}
    local base, n = "E" .. math.floor(num(e.takenT)), 1
    local ref = base
    while state.tops[ref] ~= nil do
        n = n + 1
        ref = base .. "n" .. n
    end
    e.ref, e.topDue, e.topGot = ref, due, 0
    state.tops[e.ref] = { stn = s(stn), sname = s(a.sname), fac = s(a.fac), ware = s(a.ware), pct = num(e.top), due = due, got = 0,
        pids = {}, t = num(nowS) }
    return e.ref
end
-- a verdict goes on record -> the kept / missed counts of that station change
function A.ErrandJudge(state, stn, a, kind, nowS)
    local e = a.err
    e.st, e.doneT = kind, num(nowS)
    a.thanked = num(nowS)   -- the request is closed: the plain thanks of 606 never follow a verdict
    state.kept = type(state.kept) == "table" and state.kept or {}
    state.missed = type(state.missed) == "table" and state.missed or {}
    if kind == "full" then state.kept[s(stn)] = num(state.kept[s(stn)]) + 1
    elseif kind == "none" then state.missed[s(stn)] = num(state.missed[s(stn)]) + 1 end
    return e
end
-- POWER > TRADE > REQUESTS TO YOU: the errand's chip and line -> chip | nil, text
function A.ErrandRequestText(a, nowS)
    local e = type(a) == "table" and a.err or nil
    if type(e) ~= "table" then return nil, "" end
    local what = grouped(e.amt) .. " within " .. e.hours .. " h"
    if e.st == "offered" then
        if num(nowS) - num(a.t) > askH() * 3600 then return nil, "" end
        return "ERRAND", "Errand offered: " .. what .. " of your word" .. ((num(e.top) > 0) and (", " .. e.top .. "% more if kept") or "")
    elseif e.st == "taken" then
        return "TAKEN", "Errand taken: " .. grouped(num(a.got)) .. " of " .. grouped(e.amt) .. " delivered, " .. span(num(e.due) - num(nowS)) .. " left"
    elseif e.st == "full" then
        return "KEPT", "Errand kept: all " .. grouped(e.amt) .. " in time" .. ((num(e.topDue) > 0) and (" - top-up " .. grouped(num(e.topGot))
            .. " of " .. grouped(e.topDue) .. " Cr received") or "")
    elseif e.st == "part" then return "PART KEPT", "Errand in part: " .. grouped(num(a.got)) .. " of " .. grouped(e.amt) .. " in time"
    elseif e.st == "none" then return "NOT KEPT", "Errand not kept: nothing came in " .. e.hours .. " h" end
    return nil, ""
end

-- ---------------------------------------------------------------- live
local function saveReach() if A.ReachSave then pcall(A.ReachSave) end end
local function managerOf(a, facName)
    return { name = s(a.mgr), role = "the manager of the station " .. s(a.sname) .. ((facName ~= "") and (", which belongs to " .. facName) or "") }
end
-- the offer: the manager's request, as an errand. p = the request row, a = its record (already noted, a.err set)
-- the most she may promise on this offer: the setting, and what her realm's treasury can bear for it (aic_treasury.lua). With
-- no treasury read, or Faction treasuries OFF, nothing is offered: a promise nobody can keep is not made.
function A.ErrandTopCeilFor(p, e)
    if type(p) ~= "table" or type(e) ~= "table" then return 0 end
    return A.ErrandTopCeil(A.ERRAND.top, num(e.amt) * num(p.price), function(x)
        if x <= 0 then return true end
        if not A.TreasuryCheck then return false end
        local ok, can = pcall(A.TreasuryCheck, s(p.fac), x, x)
        return ok and can == true
    end)
end
function A.ErrandOffer(p, a, facName, sender)
    a.err.topMax, a.err.top = A.ErrandTopCeilFor(p, a.err), 0
    local title, body = A.ErrandFacts(p, a.err, facName)
    local plain = "We have an open order for " .. grouped(p.amt) .. " " .. s(p.ware) .. " at about " .. grouped(p.price)
        .. " Cr each. Would you bring us " .. grouped(a.err.amt) .. " of it?"
    local function send(t, text, voiced)
        if AddUITriggeredEvent then
            pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = s(t), body = s(text) .. "\n\n" .. A.ErrandTermsLine(a),
                sender = sender, priority = "normal", cmdid = s(p.stn) })
        end
        saveReach()
        log("OFFER " .. s(sender) .. ": " .. s(a.err.amt) .. " " .. s(p.ware) .. " within " .. s(a.err.hours) .. " h"
            .. ((num(a.err.topMax) > 0) and (", top-up " .. s(a.err.top) .. "% (she may promise up to " .. s(a.err.topMax) .. "%)") or "")
            .. (voiced and " - in their own words" or " - plain"))
    end
    if A.Voice and A.VoiceFacts then
        local ok, r = pcall(A.Voice, { family = "errand", speaker = managerOf(a, s(facName)), facts = A.VoiceFacts(body),
            brief = (num(a.err.topMax) >= K.topStep) and A.ERRAND_BRIEF_TOP or A.ERRAND_BRIEF,
            plain = { title = title, body = plain, sender = sender }, sender = sender, priority = "normal", cmdid = s(p.stn),
            length = "2 to 3 sentences", key = "errand|" .. s(p.stn) .. "|" .. s(a.t),
            -- she chooses the hours; the code clamps (only while the errand is still on offer)
            onObject = function(o, raw)
                local h = type(o) == "table" and o.hours or nil
                if h == nil and type(raw) == "string" then h = raw:match('"hours"%s*:%s*"?(%d+)') end
                local saidH, saidP = A.ErrandSaid(type(o) == "table" and o.message or raw)
                if h == nil then h = saidH end
                if h ~= nil and type(a.err) == "table" and a.err.st == "offered" then a.err.hours = A.ErrandHours(h, a.err.hours) end
                -- 656: and the top-up, inside the ceiling this offer was given
                local tp = type(o) == "table" and o.top or nil
                if tp == nil and type(raw) == "string" then tp = raw:match('"top"%s*:%s*"?(%d+)') end
                if tp == nil then tp = saidP end
                if type(a.err) == "table" and a.err.st == "offered" then a.err.top = A.ErrandTopPct(tp, a.err.topMax) end
            end,
            deliver = send })
        if ok and r == true then return true end
    end
    send(title, plain, false)
    return true
end
-- the taking, on a conversation turn with that manager (aic_supply.lua SupplyOnReply hook). said = the commander's own line
function A.ErrandOnReply(obj, ctx, token, said)
    if type(obj) ~= "table" or type(ctx) ~= "table" or ctx.courier or s(ctx.role) ~= "manager" then return false end
    local h = ctx._supplyTurn
    if type(h) ~= "table" or s(h.stn) == "" or type(A._reach) ~= "table" then return false end
    -- 650 (Codex's review of the hook): only this station's own open conversation can take an errand - the same binding the supply
    -- contract uses (aic_supply.lua SupplyOnReply): the turn's station picture is still the one at hand, and the speaker is the
    -- correspondent whose channel is open. A closed channel, another correspondent or a stale picture takes nothing.
    if h ~= A._supplyHere or not (A.IsOpenCorrespondent and A.IsOpenCorrespondent(token)) then return false, "not this station's open conversation" end
    if A.ReachHydrate then A.ReachHydrate() end
    local a = type(A._reach.asks) == "table" and A._reach.asks[s(h.stn)] or nil
    if type(a) ~= "table" or type(a.err) ~= "table" or a.err.st ~= "offered" then return false end
    local flag = obj.errand
    -- 650 (Codex's review): only the agreed marker counts. "declined", "refused", "pending" or true are not her taking it.
    local flagged = type(flag) == "string" and flag:lower():gsub("^%s+", ""):gsub("%s+$", "") == "taken"
    local nowS = now()
    local ok, why = A.ErrandTakeOk(a, flagged, said, nowS, A.ERRAND.on, A.ERRAND.max, A._reach)
    if not ok then
        if flagged or A.ErrandAgrees(said) then log("NOT taken at " .. s(a.sname) .. " " .. s(h.stn) .. " - " .. s(why)) end
        return false, why
    end
    local e = A.ErrandTake(a, nowS)
    saveReach()
    ctx._supplyReplyNote = "[Errand taken: " .. grouped(e.amt) .. " " .. s(a.ware) .. " to " .. s(a.sname) .. " within " .. e.hours
        .. ((e.hours == 1) and " hour" or " hours") .. ". Every sale of it there by a ship of yours counts.]"
    log("TAKEN " .. s(a.sname) .. " " .. s(h.stn) .. ": " .. s(e.amt) .. " " .. s(a.ware) .. " within " .. s(e.hours) .. " h (due at " .. s(e.due) .. ")")
    return true
end
-- the verdict, once (aic_reachout.lua's pass calls it before any thanks). force = DEBUG RUN NOW (no minute's quiet, nothing else)
function A.ErrandVerdict(force)
    if type(A._reach) ~= "table" then return false, "no record" end
    -- 658: no verdict before the saved record is read - a top-up's reference is chosen against what is already on record
    if not A._reachLoaded then return false, "the record is not read yet" end
    local nowS = now()
    local stn, a, kind = A.ErrandDue(A._reach, nowS)
    if not a then return false, "no errand is due a verdict" end
    local facName = (A.FactionName and s(A.FactionName(a.fac))) or ""
    local ref = A.ErrandTopNote(A._reach, stn, a, kind, nowS)   -- 656: the top-up owed, on record before she speaks of it
    local title, body = A.ErrandVerdictFacts(a, kind, facName)
    local sender = s(a.mgr) .. ", " .. s(a.sname)
    local voiced = false
    if A.VoiceFrom then
        local okV, r = pcall(A.VoiceFrom, managerOf(a, facName), title, body, "normal", s(stn),
            A.ERRAND_VERDICT_BRIEF[(ref and kind == "full") and "fullTop" or kind], sender, "errand")
        voiced = okV and r == true
    end
    if not voiced and AddUITriggeredEvent then
        pcall(AddUITriggeredEvent, "ai_influence", "comms_incoming", { title = title, body = body, sender = sender, priority = "normal", cmdid = s(stn) })
    end
    A.ErrandJudge(A._reach, stn, a, kind, nowS)
    A._reach.last = nowS
    saveReach()
    log("VERDICT " .. sender .. ": " .. kind .. " - " .. s(a.got) .. " of " .. s(a.err.amt) .. " " .. s(a.ware)
        .. (voiced and " - in their own words" or " - plain") .. (force and " [run now]" or ""))
    if ref then A.ErrandTopSend(ref) end
    return true, kind
end
-- ---- 656: the top-up as a debt in the contracts ledger (md Supply_pay kind=errand -> Owe_signal -> Contract_pay; ERRAND-PAY-1)
local function topsOf() A._reach.tops = type(A._reach.tops) == "table" and A._reach.tops or {} return A._reach.tops end
-- the debt is sent to MD; sent again until MD names it back (contract_due), which a repeat cannot double: MD keeps the reference
function A.ErrandTopSend(ref)
    if type(A._reach) ~= "table" then return false end
    local t = topsOf()[s(ref)]
    if type(t) ~= "table" or t.reg or num(t.due) <= 0 or not AddUITriggeredEvent then return false end
    t.sentT, t.sent = now(), num(t.sent) + 1
    pcall(AddUITriggeredEvent, "ai_influence", "supply_pay", { kind = "errand", ref = s(ref), k = 0, fac = s(t.fac), amt = math.floor(num(t.due)),
        title = "the top-up for the " .. s(t.ware) .. " errand at " .. s(t.sname) })
    log("TOP-UP owed by " .. s(t.fac) .. ": " .. s(t.due) .. " Cr for the errand at " .. s(t.sname) .. " (" .. s(ref) .. ") - sent to the contracts ledger"
        .. ((t.sent > 1) and (", try " .. t.sent) or ""))
    return true
end
local function wire(param)
    local q = {}
    for k, v in s(param):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
    return q
end
-- MD names the debt back: it is in the ledger
function A.ErrandOwed(param)
    local q = wire(param)
    local ref = s(q.job):match("^err_(.+)$")
    if q.kind ~= "errand" or not ref or type(A._reach) ~= "table" then return false end
    local t = topsOf()[ref]
    if type(t) ~= "table" or t.reg then return false end
    t.reg = true
    saveReach()
    log("TOP-UP " .. ref .. " is in the contracts ledger")
    return true
end
-- MD paid (all, a part, or nothing yet): booked ONCE by the payment's id, saved, then acknowledged. A payment sent again is
-- acknowledged again and booked no second time. Before the record is read nothing is booked or acknowledged: MD keeps the
-- receipt and errand_ready asks for it again. -> true when this call booked something
function A.ErrandPaid(param)
    local q = wire(param)
    if q.kind ~= "errand" then return false end
    local ref = s(q.job):match("^err_(.+)$")
    if not ref then return false, "no errand reference" end
    if type(A._reach) ~= "table" or not A._reachLoaded then return false, "the record is not read yet" end
    local pid, paid = s(q.pid), math.floor(num(q.paid))
    local tops = topsOf()
    local t = tops[ref]
    if type(t) ~= "table" then
        -- money for an errand this record no longer holds: kept under its reference, so it is booked and acknowledged once
        t = { fac = s(q.fac), due = paid + num(q.left), got = 0, pids = {}, t = now(), orphan = true }
        tops[ref] = t
    end
    t.reg = true
    t.pids = type(t.pids) == "table" and t.pids or {}
    local fresh = paid > 0 and (pid == "" or t.pids[pid] == nil)
    if fresh then
        if pid ~= "" then t.pids[pid] = paid end
        t.got = num(t.got) + paid
        local a = type(A._reach.asks) == "table" and A._reach.asks[s(t.stn)] or nil
        if type(a) == "table" and type(a.err) == "table" and s(a.err.ref) == ref then a.err.topGot = t.got end
    end
    if q.left ~= nil then t.left = num(q.left) end
    saveReach()
    if paid > 0 and pid ~= "" and AddUITriggeredEvent then pcall(AddUITriggeredEvent, "ai_influence", "errand_paid_ack", { pid = pid }) end
    if fresh then
        log("TOP-UP paid: " .. paid .. " Cr by " .. s(q.fac) .. " for " .. ref .. " (" .. s(t.got) .. " of " .. s(t.due) .. " Cr received"
            .. ((num(t.left) > 0) and (", " .. s(t.left) .. " still owed") or "") .. ")")
    elseif paid > 0 then
        log("TOP-UP payment " .. pid .. " for " .. ref .. " is booked already - acknowledged again")
    else
        log("TOP-UP " .. ref .. ": nothing could be paid this time (" .. s(q.left) .. " Cr still owed)")
    end
    return fresh
end
-- once per UI load, when the record is read: MD sends again every receipt that waits for its booking or its reserve draw,
-- and a debt MD never named back is sent again
function A.ErrandReady()
    if A._errandReady or type(A._reach) ~= "table" or not A._reachLoaded or not AddUITriggeredEvent then return false end
    A._errandReady = true
    pcall(AddUITriggeredEvent, "ai_influence", "errand_ready")
    local n, nowS = 0, now()
    for ref, t in pairs(topsOf()) do
        if type(t) == "table" and not t.reg and nowS - num(t.sentT) >= K.resendS and A.ErrandTopSend(ref) then n = n + 1 end
    end
    log("READY - the record is read; receipts in waiting are asked for again" .. ((n > 0) and (", " .. n .. " debt(s) sent again") or ""))
    return true
end
-- each pass: a debt MD has not named back within two minutes is sent again
function A.ErrandTopTick()
    if type(A._reach) ~= "table" or not A._reachLoaded then return 0 end
    if not A._errandReady then A.ErrandReady() end
    local n, nowS = 0, now()
    for ref, t in pairs(topsOf()) do
        if type(t) == "table" and not t.reg and num(t.due) > 0 and nowS - num(t.sentT) >= K.resendS and A.ErrandTopSend(ref) then n = n + 1 end
    end
    return n
end
if RegisterEvent then
    RegisterEvent("AIChat.contract_due", function(_, param) pcall(A.ErrandOwed, param) end)
    RegisterEvent("AIChat.contract_paid", function(_, param)
        local ok, err = pcall(A.ErrandPaid, param)
        if not ok then log("contract_paid failed: " .. s(err)) end
    end)
    RegisterEvent("AIChat.initiative_tick", function() pcall(A.ErrandTopTick) end)
end
-- DEBUG RUN NOW (behind Test commands): the oldest taken errand reaches its deadline now. The clock moves; the outcome is whatever
-- the ships really delivered.
function A.ErrandDeadlineNow()
    if A.DEV_COMMANDS == false then return false, "test commands are off (SETTINGS > OTHER)" end
    if type(A._reach) ~= "table" then return false, "no record" end
    local pick
    for _, a in pairs(type(A._reach.asks) == "table" and A._reach.asks or {}) do
        if type(a) == "table" and type(a.err) == "table" and a.err.st == "taken" and (not pick or num(a.err.due) < num(pick.err.due)) then pick = a end
    end
    if not pick then return false, "you hold no errand" end
    pick.err.due = now()
    local ok, kind = A.ErrandVerdict(true)
    return ok, ok and ("the manager's verdict is on its way (" .. s(kind) .. ")") or s(kind)
end

if A._reachLoaded then pcall(A.ErrandReady) end   -- the record was read before this file loaded
log("aic_errand.lua loaded (errands " .. ((A.ERRAND.on == false) and "off" or "on") .. ", at once " .. s(A.ERRAND.max) .. ", size " .. s(A.ERRAND.size)
    .. ", top-up up to " .. s(A.ERRAND.top) .. "%)")
