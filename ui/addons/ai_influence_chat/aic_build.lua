-- aic_build.lua - THE INTERFACE BUILD MARKER, one owner (Claude). Ken 2026-11-05: "never work inside the same file" - the line
-- that was bumped on every deploy lived in aic_uix.lua (the core, Codex's). deploy.py refuses a Lua change without a bump here;
-- DEBUG > BUILD AND CONNECTION shows it ("Interface build"). The MD marker is md/aic_build.xml ("Systems build").
AI_Influence = AI_Influence or {}
AI_Influence.BUILD = "2026-12-22 batch 1229 (allied stations on by default in older saves too; a betrayed partner holds back from the first word)"
-- live 264: the Systems (MD) build rode only on a conversation's open parameter, so after /refreshmd + /reloadui DEBUG and
-- SETTINGS read "not reported yet - open a channel once". Ask MD for it now; md/aic_build.xml Mdbuild_req answers with its library.
-- Only a well-formed marker is kept. The boards use it while no conversation has stamped one.
AI_Influence.MdBuildLive = nil
local askedAt = nil
function AI_Influence.MdBuildAsk(now)
    now = tonumber(now)
    if now == nil then pcall(function() now = GetCurRealTime and GetCurRealTime() or nil end) end
    now = tonumber(now) or 0
    if askedAt and now - askedAt < 5 then return false end   -- at most one request every 5 s (a board redraw may ask)
    askedAt = now
    if not AddUITriggeredEvent then return false end
    return (pcall(AddUITriggeredEvent, "ai_influence", "mdbuild_req", {}))
end
function AI_Influence.MdBuildTake(v)
    v = tostring(v or "")
    if not v:match("^#%d+b%d+$") then return false end
    AI_Influence.MdBuildLive = v
    if DebugError then DebugError("[AICHAT][BUILD] Systems build " .. v .. " (asked from MD at load)") end
    return true
end
-- pure-ish: fill a HubStatus table's md from the live answer when no conversation has supplied it; ask once if neither has
function AI_Influence.MdBuildFill(st)
    if type(st) ~= "table" then return st end
    if st.md == nil and AI_Influence.MdBuildLive then st.md = AI_Influence.MdBuildLive end
    if st.md == nil then AI_Influence.MdBuildAsk() end
    return st
end
if RegisterEvent then RegisterEvent("AIChat.mdbuild", function(_, v) AI_Influence.MdBuildTake(v) end) end
AI_Influence.MdBuildAsk()
-- HEALTH-DIAG-1: ask once more on the first game ping - the ask at load can come before the game side listens, and
-- md/aic_build.xml Ui_watch reads "no ask since the load" as "the interface did not start" (Protected UI Mode)
local pollAsked = false
if RegisterEvent then
    RegisterEvent("AIChat.poll", function()
        if pollAsked then return end
        pollAsked = true
        askedAt = nil
        AI_Influence.MdBuildAsk()
    end)
end
if DebugError then DebugError("[AICHAT][BUILD] aic_build.lua loaded") end
