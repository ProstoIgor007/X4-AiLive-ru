-- aic_hire.lua - #783 HIRE A REAL PERSON IN CONVERSATION (Research Gate "Hire an NPC through a station conversation":
-- "recruit a real person who already exists on a station through conversation; the fee is actually charged; the person is
-- assigned and persists across save/reload; nobody is conjured").
--
-- The person decides: offered work in the player's service, a crew member, marine or service hand weighs it in character
-- and either declines or names a signing fee. Code validates (who may be hired, the fee's range, that the player can pay);
-- MD dry-runs the posting aboard the player's own ship, then hires the very person he is talking to - assign_hired_actor,
-- vanilla's own hire - and pays the fee to the faction they leave (conservation: money moves, nothing is minted).
-- Exploit guard (Ken, 2026-10-25: "pay a pilot a low amount ... then immediately sell their ship"): captains are NOT hireable
-- here (that is defection, #725, and a defector's ship stays with his faction); station managers and faction
-- representatives are not hireable at all. A hire never brings a ship. Its own file: aic_uix.lua is past the editor limit.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][HIRE] " .. tostring(m)) end end
-- #85 review: the realm he left, as the player reads it - MD's facname, else the engine's name; never the raw id (it fell back
-- to q.fac, in the conversation's "[Signed on: ...]" line and on his card)
local function realmOf(q)
    if A.FacDisplay then return A.FacDisplay(q.facname, q.fac, "his old realm") end
    local n = tostring(q.facname or "")
    return (n ~= "" and n ~= tostring(q.fac or "")) and n or "his old realm"
end

A.HIRE = { ROLES = { crew = true, marine = true, ["service crew"] = true }, MIN = 1000, MAX = 200000 }

-- pure: may this person be offered work? -> ok, why
function A.HireEligible(ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local fac = tostring(ctx.real_facid or "")
    if fac == "" then return false, "unknown employer" end
    if fac == "player" then return false, "already in your service" end
    if fac == "xenon" or fac == "khaak" then return false, "not a person who can be hired" end
    if not A.HIRE.ROLES[tostring(ctx.role or "")] then
        return false, (tostring(ctx.role) == "captain") and "a captain does not sign on as crew" or "not someone free to sign on"
    end
    return true
end
-- pure: the fee the person named, held to the range; nil = no usable fee
function A.HireFee(v)
    local n = tonumber(v)
    if not n or n ~= n then return nil end
    n = math.floor(n + 0.5)
    if n < A.HIRE.MIN then n = A.HIRE.MIN end
    if n > A.HIRE.MAX then n = A.HIRE.MAX end
    return n
end
-- the prompt line: the decision is theirs
function A.HirePromptBlock(ctx)
    if not A.HireEligible(ctx) then return "" end
    return " JOB OFFER: if the player offers you work in his service (to sign on with his crew), you decide - from who you are,"
        .. " what you owe your employer and how you feel about him - whether to take it. You may refuse, haggle or ask for time."
        .. " Only if you accept, include \"join\":{\"fee\":<the credits you ask to sign on, " .. A.HIRE.MIN .. " to " .. A.HIRE.MAX .. ">}"
        .. " in your JSON; you would come aboard his ship as crew."
end
-- the reply: the person accepted and named a fee -> the fee is PUT TO THE PLAYER (or he cannot pay). THE PAYMENT LAW (Ken
-- 2026-10-27, law row "A payment needs a second press"): nothing is charged when the reply lands. The offer goes on the table
-- with its amount and its payee (the faction they leave); the player's first press arms it, a second within ten seconds
-- hires (aic_menu.lua, the same arm as a conversation payment -> A.HireConfirm). A timeout re-arms; a decline ends it.
function A.HireOnReply(obj, ctx, token)
    if type(obj) ~= "table" or type(obj.join) ~= "table" then return false end
    if ctx and ctx.courier then log("join offered by letter from " .. tostring(ctx.target) .. " - hiring is done in person") return false end   -- #821
    local ok, why = A.HireEligible(ctx)
    if not ok then log("join offered by " .. tostring(ctx and ctx.target) .. " ignored - " .. tostring(why)) return false end
    local fee = A.HireFee(obj.join.fee)
    if not fee then log("join with no usable fee - ignored") return false end
    local money = tonumber(ctx.pmoney)
    if money and money < fee then
        log("HIRE " .. tostring(ctx.target) .. " asks " .. fee .. " Cr - the player has " .. money .. ": not hired")
        return false
    end
    local tm = rawget(_G, "X4_Terminal_Menu")
    if not (tm and tostring(tm.currentContext and tm.currentContext.target) == tostring(ctx.target)) then
        log("HIRE offer from " .. tostring(ctx.target) .. " not put to the player - the conversation is no longer open")
        return false
    end
    if tm._pendingAction and tm._pendingAction.control ~= "aic_hire" then
        log("HIRE offer from " .. tostring(ctx.target) .. " held back - another proposal is on the table")
        return false
    end
    local who, payname = tostring(ctx.target or "they"), tostring((ctx.faction ~= nil and tostring(ctx.faction) ~= "") and ctx.faction or ctx.real_facid)
    local role = tostring(ctx.role or "")
    -- who named the fee: his seed (else the open chat's) - the hire goes to him or to nobody (HireConfirm, MD On_hire)
    local seed = tostring(ctx.seed or ctx.npc_seed or (tm.currentContext and tm.currentContext.npc_seed) or "")
    local key, h = who .. "|" .. seed .. "|" .. role .. "|" .. fee .. "|" .. tostring(token), 5381
    for i = 1, #key do h = (h * 33 + key:byte(i)) % 4294967296 end
    tm._pendingAction = { control = "aic_hire", credits = fee, fee = fee, role = role, token = token,
                          tx = "hire-" .. string.format("%06x", h % 16777216),
                          payee = tostring(ctx.real_facid or ""), payname = payname, by = who, seed = seed, gated = false,   -- in person: authorised
                          why = "signing fee for " .. who, deliverable = who .. " signs on with your crew" }
    tm._payArmed = nil   -- a new offer is armed by a new press, never by an older one
    tm.history = tm.history or {}
    table.insert(tm.history, { role = "assistant", err = true, text = "[" .. who .. " will sign on for "
        .. ((A.FormatCredits and A.FormatCredits(fee)) or (fee .. " Cr")) .. ", paid to " .. payname .. ". Confirm or decline below.]" })
    if tm.active and tm.display then pcall(tm.display) end
    log("HIRE offered: " .. who .. " of " .. tostring(ctx.real_facid) .. " for " .. fee .. " Cr - waiting for the player's second press")
    return true
end
-- the player's SECOND press on the offer (aic_menu.lua): only now does MD hire and take the fee, once, by this press's id
function A.HireConfirm(pending, pid)
    if type(pending) ~= "table" or pending.control ~= "aic_hire" then return false end
    -- only the person who named the fee is hired by it: someone else in the chat now (the offer outlived its conversation) is refused
    local tm = rawget(_G, "X4_Terminal_Menu")
    local cc = (tm and tm.currentContext) or {}
    local cs = tostring(cc.npc_seed or cc.seed or "")
    if tostring(cc.target or "") ~= tostring(pending.by or "") or (tostring(pending.seed or "") ~= "" and cs ~= "" and cs ~= tostring(pending.seed)) then
        log("HIRE REFUSED - " .. tostring(pending.by) .. " named that fee; the chat is with " .. tostring(cc.target) .. " - nothing sent")
        return false
    end
    A._hireTok = pending.token
    pcall(function() AddUITriggeredEvent("ai_influence", "hire", { fee = pending.fee, role = tostring(pending.role or ""), pid = tostring(pid or ""),
        seed = tostring(pending.seed or ""), by = tostring(pending.by or "") }) end)
    log("HIRE confirmed: " .. tostring(pending.by) .. " for " .. tostring(pending.fee) .. " Cr to " .. tostring(pending.payee) .. " pid=" .. tostring(pid))
    return true
end

if RegisterEvent then
    RegisterEvent("AIChat.hired", function(_, param)
        local q = {}
        for k, v in tostring(param or ""):gmatch("([%w_]+)=([^|]*)") do q[k] = v end
        local tok = A._hireTok
        A._hireTok = nil
        if q.ok == "1" and tok and A.WithCard then
            A.WithCard(tok, function(c)
                if A.AddCardFact then
                    A.AddCardFact(c, "[hired] I left " .. realmOf(q) .. " and signed on with the player for " .. tostring(q.fee) .. " credits, aboard the " .. tostring(q.dest), "game_observed", 16, "career")
                end
                c.hired = { from = q.fac, fee = tonumber(q.fee), d = (A.GameDay and A.GameDay()) or 0 }
            end)
        end
        -- the engine's answer is said in the conversation too: accepted words never stand alone over a hire that failed
        local tm = rawget(_G, "X4_Terminal_Menu")
        if tm and tm.active then
            tm.history = tm.history or {}
            table.insert(tm.history, { role = "assistant", err = true, text = (q.ok == "1")
                and ("[Signed on: aboard the " .. tostring(q.dest) .. ", " .. tostring(q.fee) .. " credits paid to " .. realmOf(q) .. ".]")
                or ("[The hire fell through: " .. tostring(q.why) .. ".]") })
            if tm.display then pcall(tm.display) end
        end
        log("HIRE " .. ((q.ok == "1") and "done" or ("fell through: " .. tostring(q.why))) .. " (" .. tostring(param):sub(1, 160) .. ")")
    end)
end
log("aic_hire.lua loaded")
