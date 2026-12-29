-- aic_toplevel.lua - #855 (GH #66, Ken 2026-10-26: "add the AiLive icon into the game menu up top ... we have an icon that we use
-- on the player2 page") THE AILIVE TAB IN X4'S TOP STRIP.
--
-- Vanilla draws the top strip (map, player info, diplomacy, encyclopedia, options... and the hover strip in flight) from
-- Helper.topLevelMenus (ego_detailmonitorhelper/helper.lua:9772-9784; createTopLevelTab 9899+). An entry {id, name, icon, menu,
-- param} with no condition flags is always shown (checkTopLevelConditions 9803+). Clicking it calls
-- Helper.closeMenuAndOpenNewMenu(menu, entry.menu, param, noreturn) (scrollTopLevelInternal 10059+). The hub refuses any open it
-- did not request (its save-restore guard, aic_hub.lua onShowMenu), so that one call is wrapped to raise the hub's request flag.
-- No param: the hub reopens on the tab it was last on. Self-contained - no other mod. Its own file: aic_uix.lua is too large.
-- The icon (aic_tlt) is the Player2 game-page art, cut to the hexagon emblem by tools/gen_toplevel_icon.py.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TOPLEVEL] " .. tostring(m)) end end

A.TOPLEVEL = { id = "ailive", name = "AiLive", icon = "aic_tlt", menu = "AIC_Hub", after = "map" }

-- pure: insert the AiLive entry into a top-level list once, right after `after` (or at the end) -> index, inserted?
function A.TopLevelInsert(list, entry, after)
    if type(list) ~= "table" then return nil, false end
    for i, e in ipairs(list) do if type(e) == "table" and e.id == entry.id then return i, false end end
    local at = #list + 1
    for i, e in ipairs(list) do if type(e) == "table" and e.id == after then at = i + 1 end end
    table.insert(list, at, entry)
    return at, true
end

-- pure: a strip click that opens the hub raises its request flag; it is not opened over a comm (no portrait keep-out)
function A.TopLevelOpening(newname, hub)
    if newname == A.TOPLEVEL.menu and type(hub) == "table" then
        hub._openRequested = true
        hub.overComm = nil
        return true
    end
    return false
end

-- Helper is not there yet when this file loads (the hub logs registered=false at load), so this is retried from the poll tick
function A.TopLevelEnsure()
    local H = rawget(_G, "Helper")
    if type(H) ~= "table" or type(H.topLevelMenus) ~= "table" then return false end
    local T = A.TOPLEVEL
    local idx, added = A.TopLevelInsert(H.topLevelMenus, { id = T.id, name = T.name, icon = T.icon, shortcut = "", menu = T.menu,
        helpOverlayID = "toplevel_ailive", helpOverlayText = "" }, T.after)
    if added then log("AiLive tab added to the top strip at position " .. tostring(idx)) end
    if not H._aicTLWrapped and type(H.closeMenuAndOpenNewMenu) == "function" then
        H._aicTLWrapped = true
        local orig = H.closeMenuAndOpenNewMenu
        H.closeMenuAndOpenNewMenu = function(menu, newname, ...)
            local hub = rawget(_G, "AIC_Hub_Menu")
            if A.TopLevelOpening(newname, hub) then
                if hub.ensureRegistered then pcall(hub.ensureRegistered) end
                log("AiLive tab clicked - opening the hub")
            end
            return orig(menu, newname, ...)
        end
        log("top strip opener wrapped")
    end
    return H._aicTLWrapped == true
end

if RegisterEvent then
    RegisterEvent("AIChat.poll", function()
        if not A._tlDone then A._tlDone = A.TopLevelEnsure() end
    end)
end
pcall(function() A._tlDone = A.TopLevelEnsure() end)
log("aic_toplevel.lua loaded")
