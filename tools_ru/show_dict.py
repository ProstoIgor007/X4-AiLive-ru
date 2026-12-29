import sys
from lupa import LuaRuntime

lua = LuaRuntime(unpack_returned_tuples=True)
lua.execute("AI_Influence = {}")
lua.execute(open(r'ui/addons/ai_influence_chat/aic_ru_dict.lua', encoding='utf-8').read())
d = lua.globals().AI_Influence.RU_DICT
for k in sys.argv[1:]:
    v = d[k]
    print(k, '=>', v)
