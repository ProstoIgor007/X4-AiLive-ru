-- aic_llmread.lua - LLM-READ-1 (CLAUDE, Ken 2026-11-28: "harden the LLMs output, harden the logic for the 120b model so all
-- other models benefit"). One shared reader for a model's short JSON decision: { "<choice field>": "<one of a fixed set>",
-- "say": "<one line>" }. Every repair here is structural - it never invents a decision the model did not make:
--   * the reply arrives wrapped (code fence, harmony channel tags, a sentence of preamble) -> the object inside is read;
--   * the reply was cut off by the token cap mid-string or before the closing brace -> the string and object are closed;
--   * the choice differs only in case, punctuation or a few trailing words ("Comply.", "comply with inspection") -> that choice;
--   * the choice is a listed synonym ("surrender" -> comply) -> its choice;
--   * the model copied the menu ("comply|talk", "flee or fight") or named nothing on the list -> NO choice (the caller's own
--     deterministic fallback decides, as before);
--   * the spoken line is trimmed of stage directions, speaker labels and wrapping quotes, and capped at a sentence boundary.
-- Pure and side-effect free: callers keep their fallback; the reader only widens what counts as a readable answer.
local A = AI_Influence
if not A then return end
local function log(m) if DebugError then DebugError("[AICHAT][LLMREAD] " .. tostring(m)) end end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- close an object the token cap cut short: an open string gets its quote, then every open brace/bracket its closer
local function closeTruncated(s)
    local stack, inStr, esc = {}, false, false
    for i = 1, #s do
        local ch = s:sub(i, i)
        if inStr then
            if esc then esc = false
            elseif ch == "\\" then esc = true
            elseif ch == '"' then inStr = false end
        elseif ch == '"' then inStr = true
        elseif ch == "{" or ch == "[" then stack[#stack + 1] = ch
        elseif ch == "}" or ch == "]" then stack[#stack] = nil end
    end
    local out = s
    if esc then out = out:sub(1, -2) end
    if inStr then out = out .. '"' end
    out = out:gsub("[,:%s]+$", "")
    if out:sub(-1) == ":" then out = out .. "null" end
    for k = #stack, 1, -1 do out = out .. ((stack[k] == "{") and "}" or "]") end
    return out
end

-- A.DecodeJsonLoose(raw) -> table|nil, repaired(bool). The shared decoder first; then the cut-off repair.
function A.DecodeJsonLoose(raw)
    local txt = tostring(raw or "")
    if txt == "" then return nil, false end
    txt = txt:gsub("<|[^|]*|>", " ")                       -- harmony channel tags a reasoning model can leak
    txt = txt:gsub("```[%a]*", " ")                        -- code fences
    local obj = A.DecodeJsonObject and A.DecodeJsonObject(txt) or nil
    if type(obj) == "table" then return obj, false end
    -- the decoder the transport bundles (aic_uix binds the same one lazily; it is not a global)
    local own = rawget(_G, "AIC_HTTP")
    local lib = own and own.initLibs and own.json and own.initLibs() and own.json() or nil
    local dec = type(lib) == "table" and lib.decode or nil
    local a = txt:find("{", 1, true)
    if not (dec and a) then return nil, false end
    local ok, o2 = pcall(dec, closeTruncated(txt:sub(a)))
    if ok and type(o2) == "table" then return o2, true end
    return nil, false
end

local function sentenceCap(s, max)
    if #s <= max then return s end
    local cut = s:sub(1, max)
    local last = nil
    for p in cut:gmatch("()[%.!%?]%s") do last = p end
    if not last and cut:find("[%.!%?]$") then last = #cut end
    if last and last >= math.floor(max / 3) then return trim(cut:sub(1, last)) end
    cut = cut:gsub("%s+%S*$", "")
    return trim(cut) .. "..."
end

-- the spoken line as a player reads it: no stage directions, no "Captain:" label, no wrapping quotes, one line, capped
function A.CleanSayLine(s, max)
    s = tostring(s or "")
    s = s:gsub("\\n", " "):gsub('\\"', '"')
    s = s:gsub("%*[^%*]*%*", " "):gsub("%b[]", " ")        -- *leans forward*  [static]
    s = s:gsub("[%c]+", " "):gsub("%s+", " ")
    s = trim(s)
    -- a speaker label ("Captain Reyes: ...", "Pilot: ...") - never a one-word lead-in of the line itself ("No: we stay")
    local LABEL_WORDS = { captain = true, pilot = true, commander = true, officer = true, trader = true }
    s = s:gsub("^([%a][%w%s%.'%-]*):%s+", function(lbl)
        local words, first = 0, nil
        for w in lbl:gmatch("%S+") do words = words + 1; first = first or w:lower() end
        if #lbl <= 32 and (words >= 2 and lbl:match("^%u") or LABEL_WORDS[first or ""]) then return "" end
        return lbl .. ": "
    end)
    s = trim(s)
    for _ = 1, 2 do
        local inner = s:match('^"(.*)"$') or s:match("^'(.*)'$") or s:match("^\226\128\156(.*)\226\128\157$")
        if inner then s = trim(inner) end
    end
    return sentenceCap(s, tonumber(max) or 180)
end

-- the choice as the caller's set knows it, or nil when the model chose none (or several) of them
function A.NormalizeChoice(v, choices, synonyms)
    if type(choices) ~= "table" then return nil end
    local s = tostring(v or ""):lower()
    s = trim(s:gsub("[^%a%s_|/%-]", " "):gsub("%s+", " "))
    if s == "" then return nil end
    if choices[s] then return s end
    if type(synonyms) == "table" and synonyms[s] and choices[synonyms[s]] then return synonyms[s] end
    -- a negated answer ("do not comply", "never flee") names the opposite of its word: no choice
    for w in s:gmatch("[%a_]+") do
        if w == "not" or w == "dont" or w == "don" or w == "never" or w == "no" or w == "refuse" or w == "won" then return nil end
    end
    -- every listed word the answer names; the menu copied back ("comply|talk", "flee or fight") names two
    local named, seen = nil, {}
    for w in s:gmatch("[%a_]+") do
        local c = (choices[w] and w) or (type(synonyms) == "table" and synonyms[w] and choices[synonyms[w]] and synonyms[w]) or nil
        if c and not seen[c] then
            seen[c] = true
            if named then return nil end
            named = c
        end
    end
    return named
end

-- A.ReadChoice(raw, spec) -> { choice, say, repaired = {..} } | nil, why
-- spec = { choices = {comply=true,..}, synonyms = {surrender="comply",..}, fields = {"choice","answer"}, sayFields = {"say"},
--          sayMax = 180, tag = "TRAFFIC" }
function A.ReadChoice(raw, spec)
    spec = type(spec) == "table" and spec or {}
    local fields = spec.fields or { "choice", "answer", "action", "decision" }
    local sayFields = spec.sayFields or { "say", "line", "reply" }
    local rep = {}
    local obj, cutOff
    if type(raw) == "table" then obj = raw
    else
        obj, cutOff = A.DecodeJsonLoose(raw)
        if cutOff then rep[#rep + 1] = "cut-off reply closed" end
        if type(obj) ~= "table" then
            -- last resort, the fields by pattern (a reply too broken to decode still names its choice)
            local txt = tostring(raw or "")
            for _, f in ipairs(fields) do
                local c, after = txt:match('"' .. f .. '"%s*:%s*"([^"]*)"%s*(.?)')
                if c and after == "|" then return nil, "the menu copied back" end   -- "comply"|"talk"|... chose nothing
                if c then
                    obj = { [f] = c }
                    for _, sf in ipairs(sayFields) do
                        local sv = txt:match('"' .. sf .. '"%s*:%s*"(.-)"%s*[,}]')
                        if not sv then sv = txt:match('"' .. sf .. '"%s*:%s*"(.*)$'); if sv then cutOff = true end end
                        if sv then obj[sf] = sv break end
                    end
                    rep[#rep + 1] = "read by pattern"
                    break
                end
            end
        end
    end
    if type(obj) ~= "table" then return nil, "no readable object" end
    local rawChoice
    for _, f in ipairs(fields) do if obj[f] ~= nil then rawChoice = obj[f] break end end
    if rawChoice == nil then return nil, "no choice field" end
    local choice = A.NormalizeChoice(rawChoice, spec.choices, spec.synonyms)
    if not choice then return nil, "choice not on the list: " .. tostring(rawChoice):sub(1, 40) end
    if choice ~= tostring(rawChoice) then rep[#rep + 1] = "choice '" .. tostring(rawChoice):sub(1, 30) .. "' read as " .. choice end
    local say = ""
    for _, sf in ipairs(sayFields) do
        if type(obj[sf]) == "string" then say = obj[sf] break end
    end
    local clean = A.CleanSayLine(say, spec.sayMax)
    -- a line the cap cut mid-word ends on its last whole word, marked as trailing off
    if cutOff and clean ~= "" and not clean:find("[%.!%?\"']$") and not clean:find("%.%.%.$") then
        clean = clean:gsub("%s+%S*$", ""):gsub("[%s,;:%-]+$", "")
        clean = (clean ~= "" and (clean .. "...")) or ""
    end
    if clean ~= trim(say) then rep[#rep + 1] = "line tidied" end
    if #rep > 0 then log((spec.tag or "READ") .. " repaired: " .. table.concat(rep, "; ")) end
    return { choice = choice, say = clean, repaired = rep }
end

log("aic_llmread.lua loaded")
