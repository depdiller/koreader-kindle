local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

-- Short category labels for chapter analysis display
local CHAPTER_CATEGORY_SHORT = {
    characters = _("Cast"),
    key_figures = _("Figures"),
    locations = _("World"),
    themes = _("Ideas"),
    core_concepts = _("Concepts"),
    arguments = _("Args"),
    lexicon = _("Lexicon"),
    terminology = _("Terms"),
    timeline = _("Arc"),
    argument_development = _("Dev"),
}

local function appendRows(self_ref, items, found)
    local nav_entries = {}
    for _idx, entry in ipairs(found) do
        table.insert(nav_entries, {
            item = entry.item,
            category_key = entry.category_key,
            name = XrayParser.getItemName(entry.item, entry.category_key),
        })
    end

    -- Item list
    for _idx, entry in ipairs(found) do
        local nav_entry = nav_entries[_idx]
        local short_cat = CHAPTER_CATEGORY_SHORT[entry.category_key] or entry.category_label
        local captured_idx = _idx
        table.insert(items, {
            text = nav_entry.name,
            mandatory = string.format("[%s] %s", short_cat, T(_("%1x"), entry.count)),
            mandatory_dim = true,
            callback = function()
                self_ref:showItemDetail(nav_entry.item, nav_entry.category_key, nav_entry.name, nil, {
                    entries = nav_entries, index = captured_idx,
                })
            end,
        })
    end
end

return appendRows
