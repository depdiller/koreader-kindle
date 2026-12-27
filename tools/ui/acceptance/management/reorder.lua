local controls = ...
local ui = controls.ui
local menus = controls.menus
local top = controls.top
local press = controls.press
local button = controls.button
local tap = controls.tap
local row = controls.row

return function(plugin, probe)
    local manager = require("koassistant_ui.prompts_manager"):new(plugin)
    for _, spec in ipairs({
        {"highlight", "showHighlightMenuManager", "in_menu"},
        {"dictionary", "showDictionaryPopupManager", "in_popup"},
        {"browser", "showFileBrowserActionsManager", "in_file_browser"},
        {"input", "showInputActionsManager", "in_input", "book"},
    }) do
        local id, method, field, context = unpack(spec)
        manager[method](manager, context)
        local menu = top()
        local function order()
            local ids = {}
            for _, item in ipairs(menu.item_table) do
                if item[field] then ids[#ids+1] = item.action.id end
            end
            return ids
        end
        local function toggle()
            press(menu.item_group[2])
            coroutine.yield()
        end
        local function reset()
            press(menu.title_bar.left_button)
            tap("Reset to defaults")
            top("Reset")
            tap("OK")
            coroutine.yield()
            if not top().item_table then
                assert(top().text:find("actions reset", 1, true), top().text)
                ui:close(top())
            end
            menu = top()
        end
        reset() -- the highlight fixture starts with a non-default list
        local defaults = table.concat(order(), ",")
        for _ = #order(), 2 do
            local before = #order()
            press(row(menu, function(i) return i.action and not i[field] end))
            coroutine.yield()
            assert(#order() == before + 1, id .. " failed to enable")
        end
        local original = order()
        press(menu.item_group[2], "hold")
        assert(not button("↑").enabled and button("↓").enabled)
        tap("↓")
        local moved = order()
        assert(moved[2] == original[1] and moved[1] == original[2])
        probe(menus, id .. "-moved", table.concat(moved, ","))
        top():onClose()
        toggle()
        local after = order()
        assert(#after == #original-1 and after[1] == original[1])
        probe(menus, id .. "-toggled", table.concat(after, ","))
        reset()
        assert(table.concat(order(), ",") == defaults)
        probe(menus, id .. "-restored", menu.title .. ":" .. defaults)
        ui:close(menu)
    end
end
