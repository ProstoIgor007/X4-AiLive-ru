-- aic_directorate_boardui.lua - INTEL > THE DIRECTORATE (UI-CANVAS-3 Q1, approved by Ken 2026-11-03; the "AiLive UI - Every
-- Screen" canvas, IntelDirectorate artboard). Who directs your intelligence and who works each desk.
-- Every fact comes from the backend's AI_Influence.DirectorateLine() (the agreed contract, Agent Board 2026-11-04,
-- DEC80): this file draws only what that getter says. While the office is not established the Director is vacant and you
-- direct the Directorate yourself. APPOINT / RELEASE raise the agreed events (director_appoint, director_release,
-- caseofficer_release); the backend answers on your comms - the board never claims an appointment it did not see.
-- Opened from the INTEL header ("THE DIRECTORATE"). ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

local function log(m) if DebugError then DebugError("[AICHAT][DIRB] " .. tostring(m)) end end

local ui = A._dirbUI or { sel = nil, pick = false, msg = nil }
A._dirbUI = ui

local function list(t) return type(t) == "table" and t or {} end
local function str(v) return (v ~= nil and tostring(v) ~= "") and tostring(v) or nil end

-- pure: the getter's state -> what the board draws (directorategate / dirboarduigate)
function A.DirectorateBoard(line)
    line = type(line) == "table" and line or {}
    local out = { director = nil, candidates = {}, desks = {}, people = {} }
    -- 306 (DEC80 pairing with Codex's real view, codex/work aic_directorate_view.lua): the view's revision rides every request,
    -- and available = false means "still being read" - never an empty desk, never a vacant office the board could fill
    local av = type(line.available) == "table" and line.available or {}
    out.revision = (type(line.revision) == "string" and line.revision ~= "") and line.revision or nil
    out.officeReading, out.candidatesReading = av.office == false, av.candidates == false
    out.peopleReading = (av.readin == false) or (av.witnesses == false)
    local d = line.director
    if type(d) == "table" and str(d.name) then
        out.director = { token = d.token, name = str(d.name), rank = str(d.rank), seat = str(d.seat), since = d.since, dual = d.dual and true or false }
    end
    for _, c in ipairs(list(line.candidates)) do
        if type(c) == "table" and str(c.name) and c.token ~= nil then
            out.candidates[#out.candidates + 1] = { token = c.token, name = str(c.name), rank = str(c.rank), seat = str(c.seat), why = str(c.why) }
        end
    end
    local desks = type(line.desks) == "table" and line.desks or {}
    local ci = { key = "ci", title = "COUNTER-INTELLIGENCE", what = "Hunts the agents who work your officers.", empty = "No case officer works a file.", rows = {} }
    for _, c in ipairs(list(desks.ci)) do
        if type(c) == "table" and str(c.name) then
            ci.rows[#ci.rows + 1] = { token = c.token, name = str(c.name), rank = str(c.rank), seat = str(c.seat), dual = c.dual and true or false,
                role = "Case officer - " .. (str(c.file) or "a file"), file = c.file, detail = str(c.subject), progress = str(c.progress), since = c.since, release = true }
        end
    end
    local sc = { key = "screening", title = "SECURITY SCREENING", what = "Screens officers before a clearance is granted.", empty = "No screening is open.", rows = {} }
    for _, s in ipairs(list(desks.screening)) do
        if type(s) == "table" and str(s.name) then
            sc.rows[#sc.rows + 1] = { token = s.token, name = str(s.name), rank = str(s.rank), seat = str(s.seat), role = "Security screening",
                detail = (str(s.subject) and ("Screening " .. str(s.subject) .. (str(s.clearance) and (" for " .. str(s.clearance)) or "")) or nil),
                progress = str(s.asker) and ("Asked by " .. str(s.asker)) or nil, since = s.opened }
        end
    end
    local fo = { key = "foreign", title = "FOREIGN INTELLIGENCE", what = "Your agents abroad.", empty = "You run no agents abroad yet.", rows = {} }
    for _, f in ipairs(list(desks.foreign)) do
        if type(f) == "table" and str(f.name) then
            fo.rows[#fo.rows + 1] = { token = f.token, name = str(f.name), role = "Agent" .. (str(f.where) and (" - " .. str(f.where)) or ""), detail = str(f.cover) and ("Cover: " .. str(f.cover)) or nil,
                inCorps = f.inCorps }   -- 308 (Codex review of 306): an agent abroad is not in your corps
        end
    end
    out.desks = { ci, sc, fo }
    for _, d in ipairs(out.desks) do
        if av[d.key] == false then d.reading, d.empty = true, "Not available yet - its records are still being read." end   -- 306
    end
    for _, p in ipairs(list(line.readin)) do
        if type(p) == "table" and str(p.name) then
            out.people[#out.people + 1] = { token = p.token, name = str(p.name), rank = str(p.rank), role = "Read into the " .. (str(p.file) or "file"), detail = str(p.why) }
        end
    end
    for _, p in ipairs(list(line.witnesses)) do
        if type(p) == "table" and str(p.name) then
            out.people[#out.people + 1] = { token = p.token, name = str(p.name), rank = str(p.rank), role = "Witness - " .. (str(p.file) or "a file"), detail = str(p.what),
                inCorps = p.inCorps }   -- 308
        end
    end
    return out
end

-- the getter, read safely: no backend -> nil (the board says the office is not reachable, never invents one)
function A.DirectorateRead()
    if type(A.DirectorateLine) ~= "function" then return nil end
    local ok, line = pcall(A.DirectorateLine)
    if not ok then log("DirectorateLine failed: " .. tostring(line)); return nil end
    return line
end

local function raise(ev, payload)
    if not AddUITriggeredEvent then return false end
    AddUITriggeredEvent("ai_influence", ev, payload or {})
    log("asked " .. ev)
    return true
end

-- draw the body under the INTEL header: frame, x, y, w, h, ctx = { K, C, act, tbl, head, line, asc, SX, SY, hub }
-- 316/317: called by the hub (aic_hub.lua onUpdate) about once a second while INTEL is open: true when THE DIRECTORATE is on screen
-- and its record moved since it was drawn (live #1105b316: a redraw between the record's write and its DONE left the board on the
-- old Director, because the watch only ran while an answer was awaited)
function A.DirectorateBoardWatch()
    if ui.seenRev == nil or not (A._intbUI and A._intbUI.view == "dir") then return false end
    local ok, b = pcall(function() return A.DirectorateBoard(A.DirectorateRead()) end)
    return ok and type(b) == "table" and b.revision ~= nil and b.revision ~= ui.seenRev
end
function A.DirectorateBoardDraw(frame, x, y, w, h, ctx)
    local K, C, act, tbl, head, line, asc, SX, SY, hub = ctx.K, ctx.C, ctx.act, ctx.tbl, ctx.head, ctx.line, ctx.asc, ctx.SX, ctx.SY, ctx.hub
    local raw = A.DirectorateRead()
    local b = A.DirectorateBoard(raw)
    -- 316 (live #1105b315): after DONE the board still said "the office's record is still being read" and THE FILE still
    -- said "Asked ... The answer comes on your comms" until it was reopened. An asked line lives only until the record moves.
    -- 317 (live #1105b316): the answer to the commander's own request has landed - the asked line and the file it was asked from
    -- are settled (the file is closed, not called "changed since you opened it"; pick again to read the current record)
    if ui.msg and ui.msgRev ~= nil and b.revision ~= nil and b.revision ~= ui.msgRev then ui.msg, ui.msgRev, ui.sel = nil, nil, nil end
    ui.seenRev = b.revision
    local gap = SX(12)
    local lw = math.floor(w * 0.6)
    local rw = w - lw - gap
    local rx = x + lw + gap

    -- ================================================================ LEFT: the Director, the desks, who is read in
    local t = tbl(3, { x = x, y = y, width = lw, maxVisibleHeight = h })
    t:setColWidthPercent(3, 24)
    head(t, 3, "THE DIRECTORATE", "answers to you")
    if raw == nil then
        line(t, 3, "  The Directorate's records cannot be read right now.", C.amber)
    end
    local dir = b.director
    local r = t:addRow(true, { bgColor = C.card })
    if dir then
        r[1]:setColSpan(2):createText(asc("  " .. dir.name .. " - Director of Intelligence"), { color = C.value, fontsize = K.font(9) })
        r[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("OPEN THE FILE", { halign = "center", fontsize = K.font(7) })
        r[3].handlers.onClick = act(function() ui.sel = { name = dir.name, rank = dir.rank, seat = dir.seat, role = "Director of Intelligence", dual = dir.dual, token = dir.token, director = true,
            rev = b.revision } end)   -- 308: the revision the file was read from
        line(t, 3, "    " .. (dir.rank or "") .. ((dir.seat and (", " .. dir.seat)) or "") .. (dir.dual and " - holds the office beside the seat" or ""), C.label, K.font(7))
    elseif b.officeReading then   -- 306: the office's record is not read yet - nobody can be appointed or relieved
        r[1]:setColSpan(3):createText("  The office's record is still being read - nobody can be appointed or relieved until it is.",
            { color = C.amber, fontsize = K.font(8), wordwrap = true })
    else
        r[1]:setColSpan(2):createText("  No Director is appointed. You direct the Directorate yourself.", { color = C.label, fontsize = K.font(8), wordwrap = true })
        r[3]:createButton({ active = true, bgColor = ui.pick and C.sel or C.head, highlightColor = C.sel }):setText(ui.pick and "CANCEL" or "APPOINT A DIRECTOR", { halign = "center", fontsize = K.font(7) })
        r[3].handlers.onClick = act(function() ui.pick = not ui.pick end)
        if ui.pick then
            if #b.candidates == 0 then line(t, 3, b.candidatesReading and "    Who could hold it is still being read." or "    Nobody is put forward for the office yet.", C.label, K.font(7)) end
            for _, c in ipairs(b.candidates) do
                local cr = t:addRow(true, { bgColor = C.panel })
                cr[1]:setColSpan(2):createText(asc("    " .. c.name .. ((c.rank and (" - " .. c.rank)) or "") .. ((c.why and (": " .. c.why)) or "")), { color = C.value, fontsize = K.font(7), wordwrap = true })
                cr[3]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("APPOINT", { halign = "center", fontsize = K.font(7) })
                cr[3].handlers.onClick = act(function()
                    ui.msg = raise("director_appoint", { token = c.token, revision = b.revision }) and ("Asked: " .. c.name .. " as Director. The answer comes on your comms.") or "Not sent."
                    ui.msgRev = b.revision   -- 316
                    ui.pick = false
                end)
            end
        end
    end
    for _, d in ipairs(b.desks) do
        head(t, 3, d.title, tostring(#d.rows))
        line(t, 3, "  " .. d.what, C.label, K.font(7))
        if #d.rows == 0 then line(t, 3, "    " .. d.empty, C.grey, K.font(7)) end
        for _, p in ipairs(d.rows) do
            local on = ui.sel and ui.sel.token ~= nil and ui.sel.token == p.token and ui.sel.role == p.role
            local pr = t:addRow(true, { bgColor = C.panel })
            pr[1]:setColSpan(3):createButton({ active = true, bgColor = on and C.sel or C.card, highlightColor = C.head })
                :setText(asc("    " .. p.name .. " - " .. p.role .. ((p.dual and " (two posts)") or "")), { halign = "left", color = C.value, fontsize = K.font(7) })
            pr[1].handlers.onClick = act(function() p.rev = b.revision; ui.sel = p end)   -- 308
        end
    end
    if #b.people > 0 then
        head(t, 3, "READ IN AND WITNESSES", tostring(#b.people))
        for _, p in ipairs(b.people) do
            local pr = t:addRow(true, { bgColor = C.panel })
            pr[1]:setColSpan(3):createButton({ active = true, bgColor = (ui.sel == p) and C.sel or C.card, highlightColor = C.head })
                :setText(asc("    " .. p.name .. " - " .. p.role), { halign = "left", color = C.value, fontsize = K.font(7) })
            pr[1].handlers.onClick = act(function() p.rev = b.revision; ui.sel = p end)   -- 308
        end
    end
    if #b.people == 0 and b.peopleReading then line(t, 3, "  Who is read in, and who witnessed, is still being read.", C.grey, K.font(7)) end   -- 306
    if hub.keepScroll then hub.keepScroll("dirb_left", t) end

    -- ================================================================ RIGHT: the file of the one picked
    local f = tbl(2, { x = rx, y = y, width = rw, maxVisibleHeight = h })
    head(f, 2, "THE FILE")
    local s = ui.sel
    if ui.msg then line(f, 2, "  " .. ui.msg, C.cyan, K.font(8)) end
    if not s then
        line(f, 2, "  Pick someone on the left to read their file here.", C.label, K.font(8))
        return
    end
    line(f, 2, "  " .. s.name, C.value, K.font(10))
    line(f, 2, "  " .. s.role .. ((s.rank and (" - " .. s.rank)) or ""), C.label, K.font(8))
    if s.seat then line(f, 2, "  Seat: " .. s.seat .. (s.dual and " - two posts: the seat keeps its orders while the file answers to the Director" or ""), C.label, K.font(7)) end
    if s.detail then line(f, 2, "  " .. s.detail, C.soft, K.font(8)) end
    if s.progress then line(f, 2, "  " .. s.progress, C.label, K.font(7)) end
    -- 308 (Codex review of 306): a request carries the revision the FILE was read from, never the newest one - a file read
    -- before the record changed is not acted on in the newest record's name; pick it again to read the current one
    local stale = (s.rev ~= b.revision)
    if stale then line(f, 2, "  This file changed since you opened it. Pick it again to read the current record.", C.amber, K.font(8)) end
    local br = f:addRow(true, { bgColor = C.clear })
    if s.token ~= nil and s.inCorps ~= false then
        br[1]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("OPEN IN CORPS", { halign = "center", fontsize = K.font(7) })
        br[1].handlers.onClick = act(function()
            local cu = A._corpsUI or {}
            A._corpsUI = cu
            cu.bview, cu.selOfficer = "roster", s.token
            hub.tab = "CORPS"   -- as the FLEET board's CORPS chip does; act() redraws
        end)
    end
    if stale then
        -- nothing to act on until the file is read again
    elseif s.release and s.token ~= nil then
        br[2]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("RELEASE FROM THE FILE", { halign = "center", fontsize = K.font(7) })
        br[2].handlers.onClick = act(function()
            ui.msg = raise("caseofficer_release", { token = s.token, revision = s.rev, file = s.file }) and ("Asked: release " .. s.name .. " from the file. The answer comes on your comms.") or "Not sent."
            ui.msgRev = b.revision   -- 316
        end)
    elseif s.director and s.token ~= nil then
        br[2]:createButton({ active = true, bgColor = C.head, highlightColor = C.sel }):setText("RELIEVE AS DIRECTOR", { halign = "center", fontsize = K.font(7) })
        br[2].handlers.onClick = act(function()
            ui.msg = raise("director_release", { token = s.token, revision = s.rev }) and ("Asked: relieve " .. s.name .. " as Director. The answer comes on your comms.") or "Not sent."
            ui.msgRev = b.revision   -- 316
        end)
    end
end

if DebugError then DebugError("[AICHAT][DIRB] aic_directorate_boardui.lua loaded") end
