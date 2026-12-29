-- aic_txlog.lua - #196 SPEC-TXLOG-1: show AiLive payment reasons in X4's vanilla Transaction Log.
--
-- Every player <transfer_money> call across AiLive's MD scripts records its exact engine delta, game second timestamp,
-- counterparty and cause through Money_log -> AIChat.ledger -> aic_ledger.lua (#784). When the player opens the
-- vanilla Transaction Log (Player Info or another player-owned transaction view) on their personal account
-- (container == C.GetPlayerID()), this module pairs native eventtype == "transfer" entries 1:1 against recorded
-- ledger rows by (time, money) and fills vanilla's empty Detail column (row[4]), counterparty name and tooltip --
-- without touching any vanilla file, duplicating rows, or altering balance totals or the money graph.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][TXLOG] " .. tostring(m)) end end

A.TXLOG = A.TXLOG or { ON = true, TOL_S = 5 }

function A.TxLogSetEnabled(v)
    A.TXLOG.ON = (v ~= false and v ~= 0 and v ~= "0" and v ~= "false")
    return true
end

local function lowerText(s)
    local txt = tostring(s or "")
    local u = rawget(_G, "utf8")
    if type(u) == "table" and type(u.lower) == "function" then
        local ok, res = pcall(u.lower, txt)
        if ok and type(res) == "string" then return res end
    end
    return txt:lower()
end

local function entryIdKey(id)
    if id == nil then return "" end
    return tostring(id):gsub("U?LL$", "")
end
A.TxLogEntryKey = entryIdKey

local function cleanWho(who)
    local s = tostring(who or ""):match("^%s*(.-)%s*$") or ""
    if s ~= "" and A.StripTextCodes then s = A.StripTextCodes(s) end
    return s
end

local function cleanDetail(why)
    local s = tostring(why or ""):match("^%s*(.-)%s*$") or ""
    if s == "" then return "" end
    s = s:gsub("customs_pass", "customs pass")
         :gsub("pirate_pass", "pirate pass")
         :gsub("blockade_pass", "blockade pass")
         :gsub("derelict_lead", "derelict lead")
         :gsub("survey_packet", "survey packet")
    return s:sub(1, 1):upper() .. s:sub(2)
end

local CAUSE_LABELS = {
    { pre = "escort charter refund", label = "Escort Refund" },
    { pre = "escort charter", label = "Escort Charter" },
    { pre = "safe passage refund", label = "Passage Refund" },
    { pre = "safe passage", label = "Safe Passage" },
    { pre = "survey lead refund", label = "Survey Refund" },
    { pre = "survey lead", label = "Survey Lead" },
    { pre = "war reparations", label = "War Reparations" },
    { pre = "a contract reward", label = "Contract Reward" },
    { pre = "compensation for a revoked contract", label = "Contract Comp." },
    { pre = "tribute from a vassal", label = "Vassal Tribute" },
    { pre = "a vassalage payment", label = "Vassalage" },
    { pre = "supply contract premium", label = "Supply Premium" },
    { pre = "a negotiated settlement", label = "Negotiated Deal" },
    { pre = "a sweetener in negotiation", label = "Negotiation Gift" },
    { pre = "a gift to the people", label = "Public Gift" },
    { pre = "a warship sold", label = "Warship Sale" },
    { pre = "refund: a warship", label = "Warship Refund" },
    { pre = "refund: a hull", label = "Warship Refund" },
    { pre = "wares delivered under a deal", label = "Trade Deal" },
    { pre = "loan ", label = "Loan" },
    { pre = "signing fee for ", label = "Signing Fee" },
    { pre = "a payment in conversation", label = "Direct Payment" },
    { pre = "fleet service: refund", label = "Fleet Refund" },
    { pre = "fleet service: ", label = "Fleet Service" },
    { pre = "governor ship order refund", label = "Ship Order Refund" },
    { pre = "governor ship order", label = "Ship Commission" },
    { pre = "to station account", label = "Station Funding" },
    { pre = "from station surplus", label = "Station Surplus" },
    { pre = "allowance", label = "Allowance" },
}

-- pure: format one #784 aic_ledger row into concise vanilla Transaction Log label, tooltip detail, counterparty and search text
function A.TxLogFormat(row)
    if type(row) ~= "table" then return nil end
    local who = cleanWho(row.who)
    local why = tostring(row.why or "")
    local wlow = why:lower()
    local col4 = nil
    for _, rule in ipairs(CAUSE_LABELS) do
        if wlow:sub(1, #rule.pre) == rule.pre then
            col4 = rule.label
            break
        end
    end
    if not col4 then
        local title = (A.LedgerCause and A.LedgerCauseTitle)
            and A.LedgerCauseTitle(A.LedgerCause(why, row.tag)) or "Other"
        col4 = (title ~= "" and title ~= "Other") and title or "Direct Transfer"
    end
    local detail = cleanDetail(why)
    if detail == "" then detail = col4 end
    local search = lowerText(col4 .. " " .. detail .. (who ~= "" and (" " .. who) or ""))
    return { col4 = col4, detail = detail, who = who, search = search }
end

local function collectLedgerRows(out, list)
    for _, r in ipairs(type(list) == "table" and list or {}) do
        local d = tonumber(r and r.d) or 0
        local t = tonumber(r and r.t)
        local tag = tostring((r and r.tag) or "")
        if d ~= 0 and t and tag:sub(1, 5) ~= "rcpt:" then
            out[#out + 1] = r
        end
    end
end

-- Gather timestamped non-receipt transfer rows from active #784 ledger and already-loaded archive chunks (non-blocking).
function A.TxLogLedgerRows()
    local l = A._ledger
    if type(l) ~= "table" then return {} end
    if not A._ledgerHydrated and A.LedgerHydrate then pcall(A.LedgerHydrate) end
    local arc = l.arc
    if type(arc) == "table" and not arc.asked and A.LedgerArcHydrate then pcall(A.LedgerArcHydrate) end
    local out = {}
    if type(arc) == "table" then
        if type(arc.cache) == "table" then
            local keys = {}
            for k, rows in pairs(arc.cache) do
                if tonumber(k) and type(rows) == "table" then keys[#keys + 1] = tonumber(k) end
            end
            table.sort(keys)
            for _, k in ipairs(keys) do collectLedgerRows(out, arc.cache[k]) end
        end
        collectLedgerRows(out, arc.open)
    end
    collectLedgerRows(out, l.rows)
    return out
end

-- pure: 1:1 greedy bijective matcher between vanilla TransactionLog entries and #784 ledger rows
function A.TxLogMatchEntries(entries, ledgerRows, tolSec)
    local matches, count = {}, 0
    if type(entries) ~= "table" or type(ledgerRows) ~= "table" then return matches, count end
    local tol = tonumber(tolSec) or (A.TXLOG and tonumber(A.TXLOG.TOL_S)) or 5
    local pairsList = {}
    for ei, entry in ipairs(entries) do
        if type(entry) == "table" and entry.eventtype == "transfer" and tostring(entry.warename or "") == "" then
            local et = tonumber(entry.time)
            local em = tonumber(entry.money)
            if et and em then
                local pname = tostring(entry.partnername or ""):lower()
                for li, row in ipairs(ledgerRows) do
                    local rt = tonumber(row and row.t)
                    local rd = tonumber(row and row.d)
                    if rt and rd then
                        local dt = math.abs(et - rt)
                        if dt <= tol and math.abs(em - rd) <= 0.015 then
                            local bonus = 0
                            if pname ~= "" then
                                local whoLow = cleanWho(row.who):lower()
                                if whoLow ~= "" and pname:find(whoLow, 1, true) then bonus = 1 end
                            end
                            pairsList[#pairsList + 1] = { ei = ei, li = li, dt = dt, bonus = bonus }
                        end
                    end
                end
            end
        end
    end
    table.sort(pairsList, function(a, b)
        if a.bonus ~= b.bonus then return a.bonus > b.bonus end
        if math.abs(a.dt - b.dt) > 1e-6 then return a.dt < b.dt end
        if a.ei ~= b.ei then return a.ei < b.ei end
        return a.li < b.li
    end)
    local usedE, usedL = {}, {}
    for _, cand in ipairs(pairsList) do
        if not usedE[cand.ei] and not usedL[cand.li] then
            local entry = entries[cand.ei]
            local key = entryIdKey(entry.entryid)
            local fmt = A.TxLogFormat(ledgerRows[cand.li])
            if key ~= "" and fmt then
                usedE[cand.ei] = true
                usedL[cand.li] = true
                matches[key] = fmt
                count = count + 1
            end
        end
    end
    return matches, count
end

function A.TxLogSearchMatches(match, text)
    if type(match) ~= "table" or type(match.search) ~= "string" then return false end
    local q = lowerText(text)
    if q == "" then return false end
    return match.search:find(q, 1, true) ~= nil
end

-- Annotate rendered table_data rows in-place before frame:display(); never modifies graphdata, totals or money values.
function A.TxLogAnnotateTable(tableData, txData, matchMap)
    if type(tableData) ~= "table" or type(tableData.rows) ~= "table" or type(txData) ~= "table" or type(matchMap) ~= "table" then
        return 0
    end
    local byId = txData.transactionsByIDUnfiltered
    local logList = txData.accountLogUnfiltered
    if type(byId) ~= "table" or type(logList) ~= "table" then return 0 end
    local annotated = 0
    for _, row in ipairs(tableData.rows) do
        local rd = type(row) == "table" and row.rowdata or nil
        if rd ~= nil and rd ~= false and rd ~= "showmore" and type(rd) ~= "table" then
            local key = entryIdKey(rd)
            local m = key ~= "" and matchMap[key] or nil
            local entryIdx = m and byId[rd] or nil
            local entry = entryIdx and logList[entryIdx] or nil
            if m and type(entry) == "table" and entry.eventtype == "transfer" and tostring(entry.warename or "") == "" then
                local dirWord = (tonumber(entry.money) or 0) < 0 and "To: " or "From: "
                local tip = m.col4 .. "\n" .. m.detail .. (m.who ~= "" and ("\n" .. dirWord .. m.who) or "")
                local c3 = row[3]
                if type(c3) == "table" and c3.type == "text" and type(c3.properties) == "table" then
                    if tostring(entry.partnername or "") == "" then
                        c3.properties.text = tostring(entry.partnericonstring or "") .. (m.who ~= "" and m.who or m.col4)
                    end
                    c3.properties.mouseOverText = tip
                end
                local c4 = row[4]
                if type(c4) == "table" and c4.type == "cell" and type(c4.createText) == "function" then
                    c4:createText(m.col4, { halign = "right", mouseOverText = tip })
                end
                entry.description = m.col4 .. ": " .. m.detail
                annotated = annotated + 1
            end
        end
    end
    return annotated
end

local function playerIdKey()
    if type(A._txPlayerIdFn) == "function" then
        local ok, id = pcall(A._txPlayerIdFn)
        if ok and id ~= nil then return entryIdKey(id) end
    end
    local ok, id = pcall(function()
        local ffi = require("ffi")
        return ffi.C.GetPlayerID()
    end)
    if ok and id ~= nil then return entryIdKey(id) end
    return nil
end

local function isPlayerContainer(container)
    local pk = playerIdKey()
    local ck = entryIdKey(container)
    return pk ~= nil and pk ~= "" and ck == pk
end

local function findNewTxTable(menu, prevN)
    local frame = type(menu) == "table" and menu.infoFrame or nil
    local content = type(frame) == "table" and frame.content or nil
    if type(content) ~= "table" then return nil end
    for i = #content, (prevN or 0) + 1, -1 do
        local w = content[i]
        if type(w) == "table" and w.type == "table" and w.numcolumns == 7
            and type(w.properties) == "table" and w.properties.tabOrder == 2 then
            return w
        end
    end
    return nil
end

-- Wrap vanilla Helper.createTransactionLog and Helper.transactionLogSearchHelper once Helper loads (idempotent).
function A.TxLogEnsure()
    local H = rawget(_G, "Helper")
    if type(H) ~= "table" or type(H.createTransactionLog) ~= "function" then return false end
    if not H._aicTxSearchWrapped and type(H.transactionLogSearchHelper) == "function" then
        H._aicTxSearchWrapped = true
        local origSearch = H.transactionLogSearchHelper
        H.transactionLogSearchHelper = function(entry, text)
            if origSearch(entry, text) then return true end
            if A.TXLOG.ON == false or not A._txActive then return false end
            if type(entry) ~= "table" or entry.eventtype ~= "transfer" or tostring(entry.warename or "") ~= "" then
                return false
            end
            if not A._txMatchMap then
                local txData = H.transactionLogData
                A._txMatchMap = A.TxLogMatchEntries(txData and txData.accountLogUnfiltered, A.TxLogLedgerRows())
            end
            return A.TxLogSearchMatches(A._txMatchMap[entryIdKey(entry.entryid)], text)
        end
    end
    if not H._aicTxWrapped then
        H._aicTxWrapped = true
        local origCreate = H.createTransactionLog
        H.createTransactionLog = function(menu, container, tableProperties, refreshCallback, tableColOffset)
            if A.TXLOG.ON == false or not isPlayerContainer(container) then
                return origCreate(menu, container, tableProperties, refreshCallback, tableColOffset)
            end
            local prevN = (type(menu) == "table" and type(menu.infoFrame) == "table" and type(menu.infoFrame.content) == "table")
                and #menu.infoFrame.content or 0
            A._txActive = true
            A._txMatchMap = nil
            local results = { pcall(origCreate, menu, container, tableProperties, refreshCallback, tableColOffset) }
            local ok = results[1]
            if ok then
                local okAnn, errAnn = pcall(function()
                    local txData = H.transactionLogData
                    local tableData = findNewTxTable(menu, prevN)
                    if tableData and type(txData) == "table" then
                        local matchMap = A._txMatchMap or A.TxLogMatchEntries(txData.accountLogUnfiltered, A.TxLogLedgerRows())
                        if next(matchMap) ~= nil then
                            A.TxLogAnnotateTable(tableData, txData, matchMap)
                        end
                    end
                end)
                if not okAnn then log("annotate skipped: " .. tostring(errAnn)) end
            end
            A._txActive = nil
            A._txMatchMap = nil
            if not ok then error(results[2], 0) end
            return unpack(results, 2)
        end
        log("transaction log wrapper installed")
    end
    return H._aicTxWrapped == true
end

if RegisterEvent then
    RegisterEvent("AIChat.poll", function()
        if not A._txDone then A._txDone = A.TxLogEnsure() end
    end)
end
pcall(function() A._txDone = A.TxLogEnsure() end)
log("aic_txlog.lua loaded")
