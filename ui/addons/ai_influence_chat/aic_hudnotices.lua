-- aic_hudnotices.lua - UI-18 D2 THE NOTICE STACK IN FLIGHT (Ken approved 2026-11-03, DEC-76 D2; the "Every Screen" canvas,
-- Hud board: "what a notice looks like when the game did something"). Pure: the notices, newest on top, at most four, each in
-- the report verbs (contract row), from structured stores only - never from a model's words or a message title:
--   WAITING ON YOU   the Orders of the Day (CorpsOrders) - decisions only the player can make; a standing notice, first
--   DONE / CANCELLED / FAILED / NOT CONFIRMED   an order MD watched to its end (the flow ring, TrackerRecordEnd)
--   REFUSED          a step MD refused (the flow ring's own outcome lines)
--   LOSS             a ship of ours lost (the loss log, aic_search.lua), with its commander's fate from the MIA register
-- Who reads it: the HUD strip (aic_hudstrip.lua) draws it to the right of YOUR COMMANDERS while the player flies.
-- SETTINGS > OTHER > INTERFACE "Flight notices": ON (default) / OFF. A notice lives HUDN.life game seconds (default 5 min).
AI_Influence = AI_Influence or {}
local A = AI_Influence
A.HUDN = A.HUDN or { on = 1 }
A.HUDN.life, A.HUDN.max = A.HUDN.life or 300, 4

local function s(x) return tostring(x == nil and "" or x) end
-- engine order ids through OrderWords; the mod's own verbs by their spaces (live 176: "Callum Peterson (Helios): weapons_free")
local function plain(t) t = s(t); t = A.OrderWords and A.OrderWords(t) or t; t = A.StepWords and A.StepWords(t) or t; return (t:gsub("(%l)_(%l)", "%1 %2")) end   -- 643
-- a ship's code of one of ours reads as its commander (live 177: "Bolo Bo: delegate to FIL-787"); a code nobody answers to stays
local function named(t, names)
    return (s(t):gsub("%f[%w](%u%u%u%-%d%d%d)%f[^%w]", function(c) return names[c] end))
end
-- live 258 (2026-11-05): a refusal read "ORDERSET step 1 verb=patrol REJECTED - sector did not resolve: [Argon Prime on a standing
-- basis] (unexplored, or not a sector name)" on the flight view - the order layer's own words. The officer-facing translator
-- (aic_uix.lua InWorld) already says these as a crew would; the notice uses it too, after the step prefix it leaves when the
-- line carries no "AIC " head.
local function crew(t)
    t = s(t):gsub("^%s*AIC%s+", ""):gsub("^ORDERSET step %d+ verb=[%w_]+ REJECTED %- ", "")
    if A.InWorld then local ok, w = pcall(A.InWorld, t); if ok and type(w) == "string" then t = w end end
    return t
end
local END = { FINISHED = true, CANCELLED = true, REPLACED = true, INVALIDATED = true, UNKNOWN = true }
-- live 172: DONE said "not proof of the objective" - a system caveat on screen. The order ran its course; nothing more is claimed.
local WHY = { DONE = "The order ran its course.", CANCELLED = "Cancelled before it finished.",
              FAILED = "It could no longer be carried out.", ["NOT CONFIRMED"] = "Its end was not seen." }

-- the flow ring (newest first): every step that ENDED or was REFUSED / FAILED within `life` game seconds of `now`
function A.HudNoticesFromFlow(flow, names, now, life)
    local out = {}
    now, life, names = tonumber(now) or 0, tonumber(life) or A.HUDN.life, names or {}
    for _, e in ipairs(flow or {}) do
        local t = tonumber(type(e) == "table" and e.t) or 0
        if t > 0 then
            local who = names[s(e.cmdid)] or s(e.cmdid)
            for _, st in ipairs(e.steps or {}) do
                local ended = st.ended or (END[s(st.status):upper()] and st.status) or nil
                local v = A.FleetStepVerb and A.FleetStepVerb(st, false) or { verb = "NOT CONFIRMED", col = "dim", why = "" }
                -- 638b: a notice ages from the END of its step (a move of ten minutes was stale the moment it arrived)
                local ts = tonumber(st.endT) or t
                if (ended or v.verb == "REFUSED" or v.verb == "FAILED") and now - ts <= life then
                    local what = plain(s(st.step):gsub("^%s*step%s*%d+%s*", ""))
                    -- live 172: "DBP-934: hold to DBP-934" - an order aimed at the ship itself names no target
                    what = what:gsub("%s+to%s+" .. s(e.cmdid):gsub("%p", "%%%0") .. "$", "")
                    -- live 238: "Danielle Sato: patrol to Yoyunis ... (Asp)" read as a patrol toward a person - an order given to
                    -- another ship reads giver -> receiver: order
                    local tgt = what:match("%s+to%s+(%u%u%u%-%d%d%d)$")
                    local verbPart = tgt and what:gsub("%s+to%s+%u%u%u%-%d%d%d$", "") or nil
                    out[#out + 1] = { verb = v.verb, col = v.col, t = ts,
                        title = tgt and (who .. " -> " .. named(tgt, names) .. ": " .. ((verbPart ~= "") and verbPart or "an order"))
                            or (who .. ": " .. (what ~= "" and named(what, names) or "an order")),
                        -- 221: a failure the ship logged over the step's run is told in the engine's own words
                        text = (v.verb == "REFUSED") and named(plain((s(st.why) ~= "" and crew(st.why)) or "Refused."), names)
                            or (s(st.fail) ~= "" and s(st.fail))
                            or (v.verb == "DONE" and s(st.did) ~= "" and s(st.did))   -- 638: what it did, when the record says so
                            or (WHY[v.verb] or plain(v.why)) }
                end
            end
        end
    end
    return out
end

-- the loss log (OLDEST first). seen = { [key] = game time this session first saw it }; an entry already there when the HUD
-- first looked (seeded as 0) is old news and never a notice. -> notices for losses first seen within `life`
function A.HudLossKey(e) return s(e.id) .. "|" .. s(e.d) end
function A.HudNoticesFromLosses(lossLog, mia, seen, now, life)
    local out, fate = {}, {}
    now, life = tonumber(now) or 0, tonumber(life) or A.HUDN.life
    for _, m in ipairs(type(mia) == "table" and mia or {}) do if type(m) == "table" and s(m.seed) ~= "" then fate[s(m.seed)] = s(m.state) end end
    for _, e in ipairs(type(lossLog) == "table" and lossLog or {}) do
        local t = tonumber(seen and seen[A.HudLossKey(e)]) or 0
        if t > 0 and now - t <= life then
            local f = ({ fallen = "fallen", adrift = "adrift in a space suit", recovered = "recovered" })[fate[s(e.seed)] or ""]
            out[#out + 1] = { verb = "LOSS", col = "dim", t = t,
                title = "The " .. s(e.ship ~= nil and e.ship or "ship") .. " lost" .. (s(e.sector) ~= "" and (" in " .. s(e.sector)) or ""),
                text = (s(e.name) ~= "") and (s(e.name) .. " " .. (f or "- fate not yet known") .. ".") or "No commander aboard on record." }
        end
    end
    return out
end
-- mark what the HUD sees now: first call seeds everything as old (0); later new entries get `now`
function A.HudLossSeen(lossLog, seen, now)
    seen = seen or {}
    local first = next(seen) == nil and not seen.__seeded
    for _, e in ipairs(type(lossLog) == "table" and lossLog or {}) do
        local k = A.HudLossKey(e)
        if seen[k] == nil then seen[k] = first and 0 or (tonumber(now) or 0) end
    end
    seen.__seeded = true
    return seen
end

-- the stack: WAITING ON YOU first (it stands until decided), then the rest newest first; at most `max`
function A.HudNotices(waiting, rest, max)
    local out = {}
    max = tonumber(max) or A.HUDN.max
    local n = type(waiting) == "table" and #waiting or 0
    if n > 0 then
        out[1] = { verb = "WAITING ON YOU", col = "npc", t = math.huge,
                   title = n .. " decision" .. (n == 1 and "" or "s") .. " in the Orders of the Day",
                   text = s(waiting[1].text) }
    end
    table.sort(rest or {}, function(a, b) return (a.t or 0) > (b.t or 0) end)
    for _, r in ipairs(rest or {}) do
        if #out >= max then break end
        out[#out + 1] = r
    end
    return out
end

if DebugError then DebugError("[AICHAT][HUDN] aic_hudnotices.lua loaded") end
