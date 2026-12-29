-- aic_bluffcall.lua - CALLING A COUNCIL'S BLUFF (CALL-1..3 + B1).
--
-- Ken 2026-10-28: "a council can't lie about a fleet it doesn't have? So they can't bluff ... there's gameplay we're leaving on
-- the table." C-BLUFF-1 (batch 87) let a council bluff in public, declared - and nothing read it (s.bluffs, a dead write). Ken
-- 2026-10-29, ledger CALL-Q1 answered: "Implement your recommendations and the alternative as a secondary config in settings".
--
-- CALL-1 THE BLUFF IS AIMED: at the realm it answers (the move's target, or the realm whose ultimatum this sitting answered), and
--        that realm hears the public words (a bare "hold" otherwise reached nobody).
-- CALL-2 DEEDS JUDGE IT, NOT WORDS: CALLED when that realm presses on against the bluffer (war, an ultimatum, a demand, a
--        denunciation, a front reinforced); EXPOSED when the bluffer then concedes to it or loses a sector; WORKED when the presser
--        backs off, or nobody calls it before the bluff lapses; HELD when a called bluffer stands firm to the end.
-- CALL-3 AN EXPOSED BLUFF COSTS CREDIBILITY: counted per realm, read by every council's briefing (council.credibility), told in
--        the news; the exposed realm's own council hears who exposed it.
-- B1     THE PLAYER CALLS ONE BY DEEDS (D1 untouched - councils still never target the player): a sector of the bluffer taken by
--        the player, or its capital ships destroyed by the player, while the bluff stands, EXPOSES it - by you.
-- SETTINGS POLITICAL > COUNCILS: "Bluffs can be called" BY REALMS AND BY YOU / BY REALMS ONLY / OFF; "Bluffs are judged" BY DEEDS /
-- BY INTEL ONLY (exposed only when the realm it was aimed at has its own agents' report on the bluffer since); "A bluff stands for"
-- 1 DAY / 12 HOURS / 2 DAYS. Everything lives in the council state (s = _stratSt), saved with it. Its own file: the council file
-- is large, and this is its own subsystem.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][STRAT] " .. tostring(m)) end end
local function fname(id) return (A._stratFname and A._stratFname(id)) or tostring(id) end

A.BLUFFCALL = A.BLUFFCALL or { WHO = 2, JUDGE = 1, WINDOW = 86400 }   -- WHO 2 realms + you / 1 realms only / 0 off; JUDGE 1 deeds / 2 intel
local HOSTILE = { declare_war = true, ultimatum = true, demand_reparations = true, denounce = true, reinforce_front = true }
local CONCEDE = { seek_peace = true, surrender = true, accept_peace = true }
local BACKOFF = { seek_peace = true, accept_peace = true, offer_alliance = true }

-- pure: the realm a bluff answers - the move's target, else the realm whose ultimatum to `fac` stands (newest)
function A.BluffAim(s, fac, d, now, known)
    local tg = type(d) == "table" and tostring(d.target or "") or ""
    if tg ~= "" and tg ~= "none" and tg ~= "player" and tg ~= fac and (known == nil or known[tg]) then return tg end
    local best, bt = nil, -1
    local ttl = tonumber(A.STRAT_OFFER_TTL) or 86400
    for x, by in pairs((type(s) == "table" and type(s.ult) == "table") and s.ult or {}) do
        local t = type(by) == "table" and tonumber(by[fac]) or nil
        if t and x ~= fac and (now - t) <= ttl and t > bt and (known == nil or known[x]) then best, bt = x, t end
    end
    return best
end

-- pure on s: one council sitting's effect on the bluffs. fac sat and chose d. sec = fac's sector count now (nil = unknown),
-- day = the game day (intel rows are dated in days), intelOf(at, about, since) -> true when realm `at` holds a report on `about`
-- dated since, deedsBy(victim, since) -> "player" when the player took a sector of it or destroyed its capital ships since.
-- -> events { { kind, fac (the bluffer), by, rec } }
function A.BluffCallStep(s, fac, d, now, sec, day, intelOf, deedsBy, known)
    local cfg = A.BLUFFCALL
    local ev = {}
    if type(s) ~= "table" or (tonumber(cfg.WHO) or 0) <= 0 then return ev end
    s.bluffRec = s.bluffRec or {}
    s.exposed = s.exposed or {}
    s.bluffWorked = s.bluffWorked or {}
    local win = tonumber(cfg.WINDOW) or 86400
    local byDeeds = (tonumber(cfg.JUDGE) or 1) ~= 2
    local function close(y, rec, kind, by)
        rec.state, rec.by, rec.te = kind, by or rec.by, now
        if kind == "exposed" then
            s.exposed[y] = (tonumber(s.exposed[y]) or 0) + 1
            s.exposedLast = s.exposedLast or {}
            s.exposedLast[y] = { said = rec.said, by = rec.by, t = now }
        elseif kind == "worked" then
            s.bluffWorked[y] = (tonumber(s.bluffWorked[y]) or 0) + 1
        end
        s.bluffRec[y] = nil
        ev[#ev + 1] = { kind = kind, fac = y, by = rec.by, rec = rec }
    end
    -- 1 what the sitting's realm did to bluffs that stand (as the realm a bluff was aimed at)
    for y, rec in pairs(s.bluffRec) do
        if y ~= fac and rec.at == fac and type(d) == "table" and d.target == y then
            if rec.state == "standing" and byDeeds and HOSTILE[d.kind] then
                rec.state, rec.by, rec.tc = "called", fac, now
                ev[#ev + 1] = { kind = "called", fac = y, by = fac, rec = rec }
            elseif rec.state == "standing" and BACKOFF[d.kind] then
                close(y, rec, "worked", fac)
            end
        end
    end
    -- 2 the bluffer itself, under a call: it concedes to the caller, or it has lost a sector since it bluffed
    local mine = s.bluffRec[fac]
    if mine and mine.state == "called" and type(d) == "table" and CONCEDE[d.kind] and d.target == mine.by then
        close(fac, mine, "exposed", mine.by)
    elseif mine and mine.state == "called" and mine.sec0 and sec and tonumber(sec) < tonumber(mine.sec0) then
        close(fac, mine, "exposed", mine.by)
    end
    -- 3 every standing bluff: the player's deeds (B1), the aimed realm's intel (BY INTEL ONLY), the window
    for y, rec in pairs(s.bluffRec) do
        local by = ((tonumber(cfg.WHO) or 0) >= 2 and deedsBy) and deedsBy(y, rec.t) or nil
        if by then
            close(y, rec, "exposed", by)
        elseif not byDeeds and rec.at and intelOf and rec.day and intelOf(rec.at, y, rec.day) then
            close(y, rec, "exposed", rec.at)
        elseif now - (tonumber(rec.t) or now) > win then
            close(y, rec, (rec.state == "called") and "held" or "worked", rec.by)
        end
    end
    -- 4 a new declared bluff (C-BLUFF-1): aimed, and it stands
    if type(d) == "table" and d.bluff and d.kind ~= "settle_in_kind" then
        local at = A.BluffAim(s, fac, d, now, known)
        local rec = { t = now, day = day, at = at, said = tostring(d.statement or ""):gsub("%s+", " "):sub(1, 160),
                      truth = tostring(d.assessment or ""):gsub("%s+", " "):sub(1, 200), kind = tostring(d.kind or ""),
                      state = "standing", sec0 = sec }
        s.bluffRec[fac] = rec
        ev[#ev + 1] = { kind = "aimed", fac = fac, by = at, rec = rec }
    end
    return ev
end

-- pure: the council piece - whose public threats have proved hollow (nil = nothing to say, or OFF)
function A.BluffCredibilityBlock(fac, s)
    s = s or A._stratSt
    if type(s) ~= "table" or (tonumber(A.BLUFFCALL.WHO) or 0) <= 0 then return nil end
    local L = {}
    local ids = {}
    for z in pairs(type(s.exposed) == "table" and s.exposed or {}) do ids[#ids + 1] = z end
    table.sort(ids)
    for _, z in ipairs(ids) do
        local n = tonumber(s.exposed[z]) or 0
        if n > 0 and z ~= fac and #L < 4 then
            local last = type(s.exposedLast) == "table" and s.exposedLast[z] or nil
            L[#L + 1] = "- " .. fname(z) .. ": its public threats were exposed as bluffs " .. n .. " time(s)"
                .. ((last and last.said and last.said ~= "") and (" (last: \"" .. tostring(last.said):sub(1, 90) .. "\" - exposed by "
                    .. ((last.by == "player") and "the player" or fname(last.by)) .. ")") or "")
        end
    end
    local me, ok = tonumber(type(s.exposed) == "table" and s.exposed[fac]) or 0, tonumber(type(s.bluffWorked) == "table" and s.bluffWorked[fac]) or 0
    if me > 0 or ok > 0 then L[#L + 1] = "- your own: " .. me .. " of your bluffs exposed, " .. ok .. " that worked" end
    if #L == 0 then return nil end
    return "\nCREDIBILITY (the public record - whose threats have proved hollow; weigh their words by it):\n" .. table.concat(L, "\n")
end

-- live: called by the council record (aic_strategy.lua) after every sitting
function A.BluffCallApply(s, fac, d, now)
    local pic = A._strat and A._strat[fac]
    local day = (A.GameDay and A.GameDay()) or nil
    local function intelOf(at, about, since)
        for _, e in ipairs((A._facLedger and A._facLedger[at]) or {}) do
            if type(e) == "table" and tostring(e.src or "") == about and (tonumber(e.d) or -1) >= (tonumber(since) or 0) then return true end
        end
        return false
    end
    local function deedsBy(victim, since)
        if not A.HarmsFor then return nil end
        for _, h in ipairs(A.HarmsFor(victim, "player", { "sector_taken", "capital_lost" }, 72) or {}) do
            if (tonumber(h.t) or 0) >= (tonumber(since) or 0) then return "player" end
        end
        return nil
    end
    local ev = A.BluffCallStep(s, fac, d, now, pic and tonumber(pic.sec) or nil, day, intelOf, deedsBy, A._strat)
    for _, e in ipairs(ev) do
        local r = e.rec
        if e.kind == "aimed" then
            log("AIC STRAT BLUFF AIMED " .. e.fac .. " -> " .. tostring(e.by or "nobody in particular") .. ": \"" .. tostring(r.said):sub(1, 120) .. "\"")
            -- the realm it answers hears the public words when the move itself pressed nobody (a hold answering an ultimatum)
            if e.by and (d.target == nil or d.target == "none") and A.StratEngageApply then
                pcall(A.StratEngageApply, s, e.by, 15, fname(e.fac) .. " answered you in public: \"" .. tostring(r.said):sub(1, 120) .. "\"", A._strat)
            end
        elseif e.kind == "called" then
            log("AIC STRAT BLUFF CALLED " .. e.fac .. " by " .. tostring(e.by) .. " (" .. tostring(d.kind) .. "): \"" .. tostring(r.said):sub(1, 120) .. "\"")
        elseif e.kind == "exposed" then
            local byName = (e.by == "player") and "the player" or fname(e.by)
            log("AIC STRAT BLUFF EXPOSED " .. e.fac .. " by " .. tostring(e.by) .. ": \"" .. tostring(r.said):sub(1, 120) .. "\" | the truth was: " .. tostring(r.truth):sub(1, 160))
            pcall(function() AddUITriggeredEvent("ai_influence", "log_news", "The " .. fname(e.fac) .. "'s boast rings hollow - "
                .. ((e.by == "player") and "your forces" or byName) .. " called it. They had said: \"" .. tostring(r.said):sub(1, 140) .. "\"") end)
            if A.StratEngageApply then
                pcall(A.StratEngageApply, s, e.fac, 20, "your public boast was exposed by " .. byName .. ": \"" .. tostring(r.said):sub(1, 100) .. "\"", A._strat)
            end
        elseif e.kind == "worked" then
            log("AIC STRAT BLUFF WORKED " .. e.fac .. ((e.by and e.by ~= e.fac) and (" (" .. tostring(e.by) .. " backed off)") or " (nobody called it)"))
        elseif e.kind == "held" then
            log("AIC STRAT BLUFF HELD " .. e.fac .. " - called by " .. tostring(e.by) .. ", and it stood firm to the end")
        end
    end
    return ev
end

log("aic_bluffcall.lua loaded")
