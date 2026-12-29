import os
import lupa

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
L = lupa.LuaRuntime(unpack_returned_tuples=True)

L.execute(r'''
AI_Influence = {}
DebugError = function() end
''')

L.execute(open(os.path.join(HERE, 'aic_langprompt.lua'), encoding='utf-8').read())

L.execute(r'''
-- 1) a system message gets the prompt appended; the input list is never changed
local msgs = { { role = "system", content = "BASE" }, { role = "user", content = "hi" } }
local out = AI_Influence.LangPromptApply(msgs)
assert(#out == 2, "count")
assert(out[1].content ~= msgs[1].content, "system not changed")
assert(msgs[1].content == "BASE", "input mutated")
assert(out[1].content:find("BASE", 1, true) == 1, "base kept")
assert(out[1].content:find("Russian", 1, true), "prompt added")
assert(out[2] == msgs[2], "user turn kept")

-- 2) no system message: one is put in front
local m2 = { { role = "user", content = "hello" } }
local o2 = AI_Influence.LangPromptApply(m2)
assert(#o2 == 2 and o2[1].role == "system" and o2[2].content == "hello", "system added")

-- 3) empty prompt turns it off
AI_Influence.LangPromptSet("")
local o3 = AI_Influence.LangPromptApply(msgs)
assert(o3 == msgs, "empty prompt must return the same list")

-- 4) the default prompt is back and cleaned
assert(AI_Influence.LangPromptSet("  keep   it  short  ") == true, "set")
assert(AI_Influence.LangPromptGet() == "keep it short", "clean: " .. tostring(AI_Influence.LangPromptGet()))
assert(AI_Influence.LangPromptClean(42) == nil, "non-string rejected")

print("LANGPROMPT TESTS PASSED")
''')
