-- aic_remotecomm.lua - THE REMOTE COMM-LINK (#542, GH #12, SPEC-414-E1).
--
-- AiLive could only talk to what the player was physically next to: the engine offers its own "Comm" action on the
-- interact menu only for objects it deems in range, so a station manager across the sector - or an AI faction's
-- officer - could not be reached from the map. Verified against the extracted vanilla menu_interactmenu.lua (9.00):
-- there is NO prepareSections_on_end callback in this version (GH #12's single-source note did not hold), but
-- menu.prepareActions fills menu.actions and menu.insertInteractionContent(section, entry) is its public insert.
--
-- So: patch the ALREADY-LOADED vanilla InteractMenu (never replace it), wrap prepareActions, and when the clicked
-- object is a station or ship with a real NPC aboard and the engine offered no Comm of its own, add one whose script
-- IS vanilla's menu.buttonComm - the same conversation path vanilla uses (closeMenuForNewConversation from the 3D
-- view, returnFromInteractMenu "comm" from the map). The conversation that opens is the ordinary 'default' one, so
-- md/ai_influence_conversation.xml Add_speak_choice puts "Speak to AI" on it exactly as for a docked conversation.
-- Its own file: aic_uix.lua is past the editor limit.

local ffi = require("ffi")
local C = ffi.C

AI_Influence = AI_Influence or {}

-- RU: the interact menu is vanilla's own menu, so the widget hooks of aic_ru.lua never see the lines we insert
-- into it - translate them here through the same dictionary (aic_ru_dict.lua, loaded after this file).
local function tr(s)
    local f = AI_Influence and AI_Influence.RuTranslate
    if type(f) == "function" then
        local ok, r = pcall(f, s)
        if ok and type(r) == "string" and r ~= "" then return r end
    end
    return s
end

local function log(msg)
    if DebugError then DebugError("[AICHAT][RCOMM] " .. tostring(msg)) end
    -- RU: the same line goes to the Russian diagnostic file (aic_ru_diag.txt), see AI_Influence.RuDiag
    if AI_Influence and AI_Influence.RuDiag then pcall(AI_Influence.RuDiag, "RCOMM " .. tostring(msg)) end
end

-- pure decision (rcommgate_test.py): offer the comm-link?
--   isobj      station or ship
--   isplayer   the player's own controlled ship (never)
--   hasnpc     a real NPC aboard (pilot / manager / trader)
--   entries    what the engine already put in the menu (if it offered "comm", ours would be a duplicate)
--   isComm     optional predicate: is this entry vanilla's ACTIVE comm? #556c: vanilla's entry has NO `type` field
--              ({id, text, active, script}, menu_interactmenu.lua:6772-6879), so the old `type == "comm"` test never
--              matched a real one - live, an owned ship showed vanilla Comm AND ours. The patch passes the real test.
function AI_Influence.RemoteCommOffer(isobj, isplayer, hasnpc, entries, isComm)
    if not isobj or isplayer or not hasnpc then return false end
    isComm = isComm or function(e) return e.type == "comm" end
    -- #544b `entries` is every section of menu.actions (live: vanilla puts its own Comm under Actions, not main, and an
    -- owned ship showed both) - or a flat list of entries
    local function hasComm(list)
        for _, e in pairs(list or {}) do
            if type(e) == "table" then
                if isComm(e) then return true end
                if e.type == nil and e.text == nil and hasComm(e) then return true end
            end
        end
        return false
    end
    return not hasComm(entries)
end

-- #853 (GH #66, Ken 2026-10-26: "we have to go to the map and right-click ... it goes straight to the vanilla system ... then you
-- hit speak with AI ... extra layers") pure: offer "Hail <name>" - a channel that opens straight into the AiLive chat? On every
-- station or ship with someone aboard, except the one the player flies; alongside vanilla Comm (which keeps trade, missions and
-- hiring). Hostiles are offered too: they answer in character (Ken's choice), and comms range still decides (MD).
function AI_Influence.TalkOffer(isobj, isplayer, hasnpc)
    return (isobj and not isplayer and hasnpc) and true or false
end

-- #556 pure: offer the BATTLE TRACKER on this object? On the player's own ships (the one they fly included) - the
-- tracker is about their chain of command. The Hotkey API that was meant to open it does not fire in this environment
-- (ROADMAP: shift+C/B/V log nothing), so the interact menu is the opener that always works.
function AI_Influence.TrackerOffer(isship, isplayerowned)
    return (isship and isplayerowned) and true or false
end

-- open the hub's FLEET tab FROM the interact menu, the way vanilla opens another full menu (buttonEncyclopedia):
-- from the 3D view close-and-open, from the map hand "newmenu" back to the map
local function openTracker(menu)
    local h = rawget(_G, "AIC_Hub_Menu")
    if not (h and h.name) then log("tracker: hub menu not loaded"); return end
    h.tab = "FLEET"
    h._openRequested = true
    if h.ensureRegistered then pcall(h.ensureRegistered) end
    if menu.shown then
        if menu.interactMenuID then C.NotifyInteractMenuHidden(menu.interactMenuID, true) end
        Helper.closeMenuAndOpenNewMenu(menu, h.name, nil, true)   -- no param: hub.showMenuCallback would take a table as the tab
    else
        Helper.resetUpdateHandler()
        Helper.clearFrame(menu, 2)   -- vanilla interact menu config.layer
        Helper.returnFromInteractMenu(menu.currentOverTable, "newmenu", { h.name, nil })
    end
    menu.cleanup()
    log("tracker: opened from the interact menu (" .. (menu.shown and "3D view" or "map") .. ")")
end

-- #615 the comm-link FROM THE MAP. vanilla buttonComm hands "comm" back to the map, and the map's openComm opens the
-- default conversation only when the object has EXACTLY ONE suitable control entity; with more (a wharf: manager,
-- defence officer, engineer) it falls back to a "gMain_propertyResult" conversation that fails in MD (live, PHE-742:
-- "Property lookup failed: $object.isclass" / "Unknown property menu return value 431612") and the player sees a wheel
-- with only "(Back)". Vanilla rarely reaches that branch - it offers Comm only in range - but the remote comm-link does
-- for every multi-crew station. So on the map we choose as vanilla's own in-range Comm does (entities[1]) and open the
-- conversation with that actor through the map's own openCommWithActor. The 3D view keeps vanilla buttonComm.
local function remoteComm(menu)
    if menu.shown then return menu.buttonComm() end
    local comp = ConvertStringTo64Bit(tostring(menu.componentSlot.component))
    local ents = Helper.getSuitableControlEntities(comp, true, true)
    local map = Helper.getMenu and Helper.getMenu("MapMenu")
    if not (ents and ents[1] and map and map.openCommWithActor) then
        log("comm-link: no actor or no map route - vanilla path (" .. tostring(ents and #ents or 0) .. " entities)")
        return menu.buttonComm()
    end
    log("comm-link from the map: " .. #ents .. " suitable entities, talking to the first (as vanilla's in-range Comm does)")
    Helper.resetUpdateHandler()
    Helper.clearFrame(menu, 2)   -- vanilla interact menu config.layer
    menu.cleanup()
    map.openCommWithActor(ents[1])
end

-- #853 open the 'aic_speak' conversation with this actor: md/ai_influence_conversation.xml opens the chat at once (the path an
-- answered officer call already proves), so there is no wheel step. Same calls as vanilla Comm: buttonComm from the 3D view,
-- openCommWithActor's from the map - only the conversation name differs.
local function talk(menu, actor, name)
    local comp = ConvertStringTo64Bit(tostring(menu.componentSlot.component))
    if menu.shown then
        if menu.interactMenuID then C.NotifyInteractMenuHidden(menu.interactMenuID, true) end
        Helper.closeMenuForNewConversation(menu, "aic_speak", actor, comp, true)
        menu.cleanup()
    else
        local map = Helper.getMenu and Helper.getMenu("MapMenu")
        if not map then log("talk: the map menu is not open - nothing done"); return end
        Helper.resetUpdateHandler()
        Helper.clearFrame(menu, 2)   -- vanilla interact menu config.layer
        menu.cleanup()
        if map.closeContextMenu then map.closeContextMenu() end
        -- exactly vanilla openCommWithActor, return handler included. #853b dropped the handler to cure the wheel left on screen
        -- after END; the retest disproved that cause (the wheel stayed, the map did not reopen). The cure is AI_Influence.CloseConvMenu (#853c).
        if map.conversationMenu then Helper.closeMenuForSubConversation(map, "aic_speak", actor)
        else Helper.closeMenuForNewConversation(map, "aic_speak", actor) end
        if map.cleanup then map.cleanup() end
    end
    log("talk: channel to " .. tostring(name) .. " (" .. (menu.shown and "3D view" or "map") .. ")")
end

local function patch(menu)
    if type(menu) ~= "table" or menu.name ~= "InteractMenu" or menu._aicRemoteComm then return end
    if type(menu.prepareActions) ~= "function" or type(menu.insertInteractionContent) ~= "function" then return end
    menu._aicRemoteComm = true
    local orig = menu.prepareActions
    menu.prepareActions = function(...)
        local r = orig(...)
        local inserted = false
        local ok, err = pcall(function()
            local comp = menu.componentSlot and menu.componentSlot.component
            if not comp or comp == 0 or not menu.actions or not menu.actions["main"] or not menu.buttonComm then
                log("prepareActions skipped - comp=" .. tostring(comp) .. " actions=" .. tostring(menu.actions ~= nil)
                    .. " main=" .. tostring(menu.actions and menu.actions["main"] ~= nil))
                return
            end
            local isobj = C.IsComponentClass(comp, "station") or C.IsComponentClass(comp, "ship")
            local isplayer = (comp == C.GetPlayerControlledShipID())
            local hasnpc = false
            if isobj and Helper and Helper.getSuitableControlEntities then
                local ents = Helper.getSuitableControlEntities(ConvertStringTo64Bit(tostring(comp)), true, true)
                hasnpc = (ents ~= nil and ents[1] ~= nil)
            end
            log("prepareActions comp=" .. tostring(comp) .. " obj=" .. tostring(isobj) .. " npc=" .. tostring(hasnpc)
                .. " vanilla=" .. tostring(r))
            -- vanilla's comm, and only when it is ACTIVE: an out-of-range (inactive) Comm is exactly when ours is wanted
            local commMOT = Helper.getInputMouseOverText and Helper.getInputMouseOverText("INPUT_ACTION_COMM_ACTION") or nil
            local function vanillaComm(e)
                if e.type == "comm" then return true end
                if e.active == false then return false end
                return (e.script ~= nil and e.script == menu.buttonComm) or (commMOT ~= nil and e.mouseOverText == commMOT)
            end
            if AI_Influence.RemoteCommOffer(isobj, isplayer, hasnpc, menu.actions, vanillaComm) then
                menu.insertInteractionContent("main", { type = "comm", text = tr("Comm-link (AiLive)"), script = function() return remoteComm(menu) end,
                    mouseOverText = tr("Open a channel to whoever is in command aboard - then choose Speak to AI") })
                inserted = true
            end
            -- #853 "Hail <name>" (Ken 2026-10-26 renamed it from Talk to <name>): straight into the chat, beside vanilla Comm
            if AI_Influence.TalkOffer(isobj, isplayer, hasnpc) then
                local ents = Helper.getSuitableControlEntities(ConvertStringTo64Bit(tostring(comp)), true, true)
                local actor = ents and ents[1]
                local okN, name = pcall(GetComponentData, actor, "name")
                name = (okN and name and name ~= "") and tostring(name) or nil
                menu.insertInteractionContent("main", { type = "aic_talk", text = name and (tr("Hail: ") .. name) or tr("Hail whoever is in command"),
                    script = function() return talk(menu, actor, name) end,
                    mouseOverText = name and (tr("Open a channel to ") .. name) or tr("Open a channel") })
                inserted = true
            end
            -- #556 the battle tracker, on the player's own ships
            local isship = C.IsComponentClass(comp, "ship")
            local owned = isship and GetComponentData(ConvertStringTo64Bit(tostring(comp)), "isplayerowned") or false
            if AI_Influence.TrackerOffer(isship, owned) then
                menu.insertInteractionContent("main", { type = "aic_tracker", text = tr("Battle Tracker (AiLive)"),
                    script = function() return openTracker(menu) end,
                    mouseOverText = tr("Your chain of command, its orders and the enemy picture as you know it") })
                inserted = true
            end
        end)
        if not ok then log("prepareActions patch error: " .. tostring(err)) end
        -- #542c vanilla returns false when the engine has NO player actions for the object (a distant AI station), and
        -- the caller then closes the menu (menu_interactmenu.lua:3405) - our comm-link is something to show
        if inserted and not r then return true end
        return r
    end
    log("InteractMenu patched - remote comm-link offered on stations and ships with an NPC aboard")
end

-- the interact menu may register before or after this file. Vanilla adds it with a bare table.insert(Menus, menu)
-- (menu_interactmenu.lua:470), not Helper.registerMenu, so a late registration is invisible to the wrapper below:
-- AI_Influence.RemoteCommEnsure re-scans Menus and is also called from the 1 s poll tick until it has patched.
function AI_Influence.RemoteCommEnsure()
    if AI_Influence._aicRemotePatched then return true end
    if type(Menus) ~= "table" then return false end
    for _, m in ipairs(Menus) do
        patch(m)
        if type(m) == "table" and m._aicRemoteComm then AI_Influence._aicRemotePatched = true end
    end
    return AI_Influence._aicRemotePatched == true
end
if not AI_Influence.RemoteCommEnsure() then
    log("InteractMenu not registered yet (" .. ((type(Menus) == "table") and (#Menus .. " menus") or "no Menus table") .. ") - will patch from the poll tick")
end
if Helper and type(Helper.registerMenu) == "function" and not AI_Influence._aicRegWrapped then
    AI_Influence._aicRegWrapped = true
    local origReg = Helper.registerMenu
    Helper.registerMenu = function(m, ...)
        local r = origReg(m, ...)
        pcall(patch, m)
        return r
    end
end

log("aic_remotecomm.lua loaded")
