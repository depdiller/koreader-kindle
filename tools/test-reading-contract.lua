-- Run from the repository root with luajit tools/test-reading-contract.lua.
local Actions = dofile("addons/modules/kindlehf/selection/actions.lua")
local Lifecycle = dofile("addons/modules/kindlehf/selection/lifecycle.lua")

local registry = {
    [99] = true,
    ["01_select"] = true, ["05_wikipedia"] = true, ["09_view_html"] = true,
    ["12_generate_qr_code"] = true, ["02_highlight"] = true,
}
assert(table.concat(Actions.candidates(registry, nil), ",") == "02_highlight")
assert(table.concat(Actions.candidates(registry, 3), ",") == "01_select,02_highlight")

local inherited = { callback = function() end, hold_callback = function() end }
local visible = {
    ["01_select"] = { id = "select" },
    ["02_highlight"] = {}, ["04_note"] = {}, ["06_search"] = {},
    ["80_copy"] = { enabled = false }, ["03_translate"] = {}, ["05_dict"] = {},
    ["91_plugin"] = { id = "plugin" }, ["08_tool"] = { id = "tool" },
    ["koassistant_dialog"] = { id = "ask" },
    ["90_01_koassistant_custom"] = { text = "Custom (KOA)" },
    ["90_02_koassistant_explain"] = setmetatable({ id = "explain" }, { __index = inherited }),
    ["90_03_koassistant_quick_define"] = { id = "first" },
    ["90_04_koassistant_quick_define"] = { id = "last" },
    ["90_05_koassistant_quick_define"] = { enabled = false },
    ["90_06_koassistant_other"] = { text = "Other", enabled = false },
    ["90_07_koassistant_more"] = { text = "More" },
}
local ids = Actions.candidates(visible, 2)
local labels = { definition = "Define", explain = "Explain", ask = "Ask ←" }
local function resolve(id) return visible[id] end
local icons, tools, ai = Actions.group(ids, resolve, labels)
local roles = {}
for i, item in ipairs(icons) do roles[i] = item.role end
assert(table.concat(roles, ",") ==
    "search_selection,save_book_highlight,book_note,copy_selection,translate_selection,lookup_selection")
assert(icons[4].button.enabled == false)
assert(#tools == 3 and tools[1].id == "extend_book_selection")
assert(tools[2].id == "tool" and tools[3].id == "plugin")
assert(#ai == 5 and ai[1].id == "last" and ai[1].text == "Define")
assert(ai[2].text == "Explain" and ai[3].text == "Ask ←")
assert(ai[2].callback == inherited.callback and ai[2].hold_callback == inherited.hold_callback)
assert(ai[4].text == "Custom" and ai[5].text == "More")

-- A second show cannot inherit widths, callback overrides or labels from the first.
icons[1].button.width, tools[1].id, ai[4].callback = 123, "changed", "wrapped"
assert(visible["01_select"].id == "select")
assert(visible["90_01_koassistant_custom"].text == "Custom (KOA)")
visible["05_dict"] = nil
icons, tools, ai = Actions.group(ids, resolve, labels)
assert(#icons == 5 and not icons[1].button.width and tools[1].id == "extend_book_selection")
assert(not ai[4].callback)
visible = { koassistant_dialog = { enabled = false } }
icons, tools, ai = Actions.group(ids, resolve, labels)
assert(#icons == 0 and #tools == 0 and #ai == 0)
visible.koassistant_dialog.enabled = true
icons, tools, ai = Actions.group(ids, resolve, labels)
assert(#ai == 1 and ai[1].text == labels.ask)

-- A failed child close keeps the original owner available for retry unless it
-- already left the stack or a reentrant callback installed a replacement.
assert(Lifecycle.afterCloseFailure(nil, "root", true) == "root")
assert(Lifecycle.afterCloseFailure(nil, "root", false) == nil)
assert(Lifecycle.afterCloseFailure("new", "root", true) == "new")
assert(Lifecycle.afterCloseFailure("new", "root", false) == "new")
assert(Lifecycle.clear("root", 2, 2) == "consume")
assert(Lifecycle.clear("root", 2, 1) == "ignore")
assert(Lifecycle.clear("root", 2, nil) == "ignore")
assert(Lifecycle.clear(nil, 2, 1) == "ignore")
assert(Lifecycle.clear(nil, nil, 2) == "ignore")
assert(Lifecycle.clear(nil, 2, 2) == "clear")
assert(Lifecycle.clear(nil, 2, nil) == "clear")
print("Reading action order, grouping, ownership and delayed clear passed")
