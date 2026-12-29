-- aic_tribute.lua - #785 TRIBUTE IS PAID BY THE VASSAL (SPEC-4X-POWER-01: "tribute conservation: missing payer funds must
-- block actual payment; reward_player credit grants do not pass"). The bridge between the vassal registry (MD aic_politics)
-- and the faction treasuries (aic_treasury.lua, which by law 4a stays a mod-side ledger and moves nothing itself).
-- Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local function log(msg) if DebugError then DebugError("[AICHAT][TRIBUTE] " .. tostring(msg)) end end
-- #785 TRIBUTE IS PAID BY THE VASSAL (SPEC-4X-POWER-01 "tribute conservation"). MD states what is due; this decides what the
-- vassal can really pay - a real account: its money; a dummy account: its treasury reserve (the SPEC-618 ceiling's savings,
-- the same that negotiations draw on). With treasuries OFF only a real engine account can pay (SPEC4X H4 / ruling8.1).
-- MD rechecks that setting before payment. A shortfall is a fact on the log, never paid. pure: -> amount, reason
function AI_Influence.TributePayable(due, acct, money, reserve, treasOn)
    due = math.floor(tonumber(due) or 0)
    if due <= 0 then return 0, "nothing due" end
    if tostring(acct) == "1" then
        local m = math.floor(tonumber(money) or 0)
        if m <= 0 then return 0, "its account is empty" end
        return math.min(due, m), (m < due) and "its account holds less than is due" or nil
    end
    if treasOn == false then return 0, "it has no funded account with Faction treasuries OFF" end
    if reserve == nil then return 0, "its treasury has not been assessed yet" end
    local r = math.floor(tonumber(reserve) or 0)
    if r <= 0 then return 0, "its treasury is exhausted" end
    return math.min(due, r), (r < due) and "its treasury holds less than is due" or nil
end
-- #811 (Ken 2026-10-25: "5m every 5 minutes is absurd, players should not get rich off tribute. It should be capped at
-- something much lower, and the benefit of vassalage should be more political"). The oath's rate (1-10) is a PERCENT of
-- the vassal's real income per hour (aic_treasury.TreasuryIncome, from its census picture), never above CEIL_HOUR, paid per
-- TICK_MIN cycle - from what it holds, as before. Live before this: Hatikvah (~420k Cr/h income) owed 5,000,000 every 5
-- minutes; every cycle took its whole reserve and its people's loyalty sat at 0. Bannerlord's TributeSystem is the same
-- shape: a negotiated daily amount, paid only from the payer's gold. Unknown income = nothing due (never invented).
AI_Influence.TRIBUTE = { CEIL_HOUR = 100000, TICK_MIN = 5 }
-- pure: the tribute due for one cycle -> amount, reason
function AI_Influence.TributeDue(rate, incomePerHour)
    local r = math.max(0, math.min(10, tonumber(rate) or 0))
    local inc = tonumber(incomePerHour)
    if r <= 0 then return 0, "no rate" end
    if not inc or inc <= 0 then return 0, "its income has not been assessed yet" end
    local perHour = math.min(AI_Influence.TRIBUTE.CEIL_HOUR, inc * r / 100)
    return math.floor(perHour * AI_Influence.TRIBUTE.TICK_MIN / 60), nil
end
-- the terms in words, for every prompt and the POWER tab (one source)
function AI_Influence.TributeTermsText(rate)
    return tostring(rate or "?") .. "% of its income (at most " .. AI_Influence.TRIBUTE.CEIL_HOUR .. " Cr an hour)"
end
if RegisterEvent then
    RegisterEvent("AIChat.tribute_due", function(_, param)
        local q = {}
        for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
        local e = (AI_Influence.TREASURY_ENABLED and q.acct ~= "1") and AI_Influence.TreasuryEntry(q.vid) or nil
        -- #795 live: after a UI reload the census pictures return only with the next 10-minute census, so TreasuryEntry is
        -- nil and every cycle read "not assessed" though the vassal's books are saved. Its STORED reserve is used as it
        -- stands (no accrual - conservative); what it pays is reconciled at its next census (TreasuryMove defers it).
        if not e and AI_Influence.TREASURY_ENABLED and q.acct ~= "1" then
            if AI_Influence.TreasuryHydrate then pcall(AI_Influence.TreasuryHydrate) end
            local st = AI_Influence._treasL and AI_Influence._treasL.fac and AI_Influence._treasL.fac[tostring(q.vid)]
            -- payments already deferred (no picture yet) count against it, so the same credits are never spent twice
            local pend = AI_Influence._treasL and AI_Influence._treasL.pend and tonumber(AI_Influence._treasL.pend[tostring(q.vid)]) or 0
            if type(st) == "table" and tonumber(st.r) then e = { r = math.max(0, math.floor(tonumber(st.r) + pend)) } end
        end
        -- #811 the due is a share of its real income (MD's figure is only an upper bound now)
        local v = AI_Influence._vassals and AI_Influence._vassals[tostring(q.vid)]
        local pic = AI_Influence.TreasuryPic and AI_Influence.TreasuryPic(tostring(q.vid))
        local inc = pic and AI_Influence.TreasuryIncome and AI_Influence.TreasuryIncome(pic, AI_Influence._strat) or nil
        local due, dwhy = AI_Influence.TributeDue(v and v.trib or 5, inc)
        q.due = math.min(math.floor(tonumber(q.due) or 0), due)
        if q.due <= 0 then
            log("AIC TRIBUTE " .. tostring(q.vid) .. ": nothing due this cycle - " .. tostring(dwhy or "nothing due"))
            return
        end
        local amt, why = AI_Influence.TributePayable(q.due, q.acct, q.money, e and e.r, AI_Influence.TREASURY_ENABLED)
        pcall(function() AddUITriggeredEvent("ai_influence", "tribute_pay", { vid = tostring(q.vid), amt = amt, due = q.due }) end)
        log("AIC TRIBUTE " .. tostring(q.vid) .. ": due " .. tostring(q.due) .. ", payable " .. amt .. ((why and why ~= "") and (" - " .. why) or ""))
        if amt < q.due and AI_Influence.HarmRecord then   -- #898 M9 the shortfall, dated (vassal -> its suzerain, the player)
            pcall(AI_Influence.HarmRecord, { k = "tribute_short", by = tostring(q.vid), on = "player", val = q.due - amt, src = "lua:tribute", vs = 1,
                dk = "trib:" .. tostring(q.vid) .. ":" .. math.floor(((AI_Influence.GameSeconds and AI_Influence.GameSeconds()) or 0) / 3600) })
        end
    end)
    RegisterEvent("AIChat.tribute_paid", function(_, param)
        local q = {}
        for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
        local paid = math.floor(tonumber(q.paid) or 0)
        if paid > 0 and q.vid and q.vid ~= "" then AI_Influence.TreasuryMove(q.vid, "player", paid, "tribute to the player") end
    end)
end
log("aic_tribute.lua loaded")
-- #795b the vassals' books are read when this loads, not when the first tribute falls due (live: the first cycle after a
-- /reloadui asked for them and they arrived 0.03 s too late)
if AI_Influence.TreasuryHydrate then pcall(AI_Influence.TreasuryHydrate) end
