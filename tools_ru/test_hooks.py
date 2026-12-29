import os
import lupa

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ui', 'addons', 'ai_influence_chat')
L = lupa.LuaRuntime(unpack_returned_tuples=True)

harness = r'''
-- minimal stand-in for X4's helper.lua widget prototypes
Helper = {}
local widgetPrototypes = {}
local widgetMetatables = {}
local function mk(name, base)
    widgetPrototypes[name] = {}
    widgetMetatables[name] = { __index = widgetPrototypes[name] }
    if base then setmetatable(widgetPrototypes[name], widgetMetatables[base]) end
end
mk("cell")
mk("text", "cell")
mk("button", "cell")
mk("dropdown", "cell")
mk("editbox", "cell")
mk("icon", "cell")
mk("checkbox", "cell")
mk("table")
mk("frame")

function widgetPrototypes.cell:createText(text, properties)
    self.type = "text"; self.properties = properties or {}; self.text = text
    setmetatable(self, widgetMetatables.text)
    return self
end
function widgetPrototypes.cell:createButton(properties)
    self.type = "button"; self.properties = properties or {}
    setmetatable(self, widgetMetatables.button)
    return self
end
function widgetPrototypes.button:setText(text, properties)
    self.text = text; self.prop2 = properties
    return self
end
function widgetPrototypes.button:setText2(text, properties)
    self.text2 = text
    return self
end
function widgetPrototypes.cell:createDropDown(options, properties)
    self.type = "dropdown"; self.options = options; self.properties = properties or {}
    setmetatable(self, widgetMetatables.dropdown)
    return self
end
function widgetPrototypes.cell:createEditBox(properties)
    self.type = "editbox"; self.properties = properties or {}
    setmetatable(self, widgetMetatables.editbox)
    return self
end
function widgetPrototypes.editbox:setText(text, properties) self.text = text; return self end

function widgetPrototypes.table:addRow(rowdata, properties)
    local row = { table = self }
    local cell = { row = row, index = 1, type = "cell", properties = {}, handlers = {} }
    setmetatable(cell, widgetMetatables.cell)
    row[1] = cell
    return row
end
function widgetPrototypes.frame:addTable(n, properties)
    local t = { numcolumns = n, properties = properties or {} }
    setmetatable(t, widgetMetatables.table)
    return t
end

Helper.createFrameHandle = function(menu, properties)
    local f = { menu = menu, type = "frame", properties = properties or {} }
    setmetatable(f, widgetMetatables.frame)
    return f
end
'''

L.execute(harness)
L.execute(open(os.path.join(HERE, 'aic_ru_dict.lua'), encoding='utf-8').read())
L.execute(open(os.path.join(HERE, 'aic_ru.lua'), encoding='utf-8').read())

L.execute(r'''
local f = Helper.createFrameHandle({ name = "test" }, {})
local t = f:addTable(2, {})
local r = t:addRow(false, {})
local c1 = r[1]
c1:createText("DOSSIER", { halign = "center" })
assert(c1.text == "ДОСЬЕ", "createText not translated: " .. tostring(c1.text))

local r2 = t:addRow(false, {})
local c2 = r2[1]
c2:createButton({ active = true }):setText("CLOSE", { halign = "center" })
assert(c2.text == "ЗАКРЫТЬ", "button setText not translated: " .. tostring(c2.text))

local r3 = t:addRow(false, {})
local c3 = r3[1]
c3:createText("SHOW ON MAP", { mouseOverText = "SHOW ON MAP" })
assert(c3.text == "ПОКАЗАТЬ НА КАРТЕ", "text: " .. tostring(c3.text))
assert(c3.properties.mouseOverText == "ПОКАЗАТЬ НА КАРТЕ", "tooltip: " .. tostring(c3.properties.mouseOverText))

local r4 = t:addRow(false, {})
local c4 = r4[1]
local opts = { { id = "on", text = "ON", icon = "" }, { id = "off", text = "OFF", icon = "" } }
c4:createDropDown(opts, { startOption = "on" })
assert(c4.options[1].text == "ВКЛ", "dropdown opt1: " .. tostring(c4.options[1].text))
assert(c4.options[2].text == "ВЫКЛ", "dropdown opt2: " .. tostring(c4.options[2].text))
assert(opts[1].text == "ON", "original options table must stay untouched")

local r5 = t:addRow(false, {})
local c5 = r5[1]
c5:createEditBox({ defaultText = "SEARCH" })
assert(c5.properties.defaultText == "ПОИСК", "editbox defaultText: " .. tostring(c5.properties.defaultText))

local r6 = t:addRow(false, {})
local c6 = r6[1]
c6:createButton({ active = true }):setText("[+]  CONNECTION   (3)", { halign = "left" })
assert(c6.text == "[+]  ПОДКЛЮЧЕНИЕ   (3)", "group header: " .. tostring(c6.text))

local r7 = t:addRow(false, {})
local c7 = r7[1]
c7:createButton({ active = true }):setText("[-]  PROMPTS   (1)", { halign = "left" })
assert(c7.text == "[-]  ПРОМТЫ   (1)", "group header open: " .. tostring(c7.text))

print("ALL HOOK TESTS PASSED")
''')
