-- aic_langprompt.lua - the language prompt sent to the neural network (RU localization)
--
-- The mod has no language setting of its own: the model answers in the language its system prompt and the
-- conversation are written in. This module keeps one editable instruction that is appended to the system
-- message of every request (SETTINGS > OTHER > PROMPTS). Machine-readable tokens stay as the prompt asks
-- them: JSON keys, ids, enum values and command words are never translated by this instruction.

AI_Influence = AI_Influence or {}
local A = AI_Influence
local function log(m) if DebugError then DebugError("[AICHAT][LANG] " .. tostring(m)) end end

A.LANG_PROMPT = A.LANG_PROMPT or {}
A.LANG_PROMPT_DEFAULT = A.LANG_PROMPT_DEFAULT or ("Write every player-visible reply, report, dialogue and narrative in Russian. "
    .. "Keep JSON keys, ids, enum values, command words and any other literal tokens exactly as the prompt specifies (in English).")
if A.LANG_PROMPT.text == nil then A.LANG_PROMPT.text = A.LANG_PROMPT_DEFAULT end

local MAX = 800

-- pure: one line of text, trimmed, whitespace collapsed, capped; nil when it is not a string
function A.LangPromptClean(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("\r", " "):gsub("\n", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #v > MAX then v = v:sub(1, MAX):gsub("%s+$", "") end
    return v
end

function A.LangPromptSet(v)
    local c = A.LangPromptClean(v)
    if c == nil then return false end
    A.LANG_PROMPT.text = c
    return true
end

function A.LangPromptGet()
    return tostring(A.LANG_PROMPT.text or "")
end

-- pure: a copy of the message list with the prompt appended to its system message; the input is never changed.
-- No system message at all: one is put in front, so the instruction still reaches the model.
function A.LangPromptApply(messages)
    local text = A.LangPromptGet()
    if text == "" or type(messages) ~= "table" or #messages == 0 then return messages end
    local out, changed = nil, false
    for i = 1, #messages do
        local m = messages[i]
        if type(m) == "table" and m.role == "system" then
            if not out then out = {}; for j = 1, #messages do out[j] = messages[j] end end
            local m2 = {}
            for k, v in pairs(m) do m2[k] = v end
            local content = type(m.content) == "string" and m.content or ""
            m2.content = (content == "") and text or (content .. "\n\n" .. text)
            out[i] = m2
            changed = true
        end
    end
    if not changed then
        out = { { role = "system", content = text } }
        for j = 1, #messages do out[#out + 1] = messages[j] end
    end
    return out
end

log("aic_langprompt.lua loaded")
