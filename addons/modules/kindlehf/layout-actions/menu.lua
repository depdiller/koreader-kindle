local ButtonDialog = require("ui/widget/buttondialog")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local Screen = require("device").screen
local _ = require("gettext")

local function panel(owner, parent)
    if owner == "book" then return parent.highlight_dialog end
    if owner == "article" then return parent._definition_popup end
    return parent
end

-- Keep the selection and its owner alive. Close only this menu before
-- handing a command back to the original popup or translation dock.
local function show(owner, parent, actions)
    local host = panel(owner, parent)
    if not Windows.isActive(host) then return end
    local buttons = host.button_table or host
    local trigger = buttons:getButtonById("layout_more")
    if not trigger or not trigger.dimen then return end
    local context, selected = parent.context, parent.selected_translation
    local reader = parent.ui
    local document, selection = reader and reader.document, parent.selected_text
    local article = parent.results and parent.results[parent.dict_index]
    local menu
    local function route(run)
        if not run then return end
        return function(...)
            if not Windows.isActive(menu) then return end
            Windows.close(menu)
            if panel(owner, parent) ~= host or not Windows.isActive(host) then return end
            if context ~= parent.context or selected ~= parent.selected_translation then return end
            if reader and (reader._kindle_closing_document or reader.document ~= document) then return end
            if owner == "book" and parent.selected_text ~= selection then return end
            if article and parent.results[parent.dict_index] ~= article then return end
            return run(...)
        end
    end
    local rows = {}
    local width = math.min(Screen:scaleBySize(356), Screen:getWidth() - 2 * Layout.selectionSideMargin())
    local inner = width - Layout.menuFrameWidth()
    for i, action in ipairs(actions) do
        local item = {}
        for key, value in pairs(action) do item[key] = value end
        item.callback = route(action.callback)
        item.hold_callback = route(action.hold_callback)
        item.align = "left"
        if not Layout.fit({ item }, inner) then
            item.width = inner
            Layout.wrapLabel(item, 3)
        end
        rows[i] = { item }
    end
    menu = ButtonDialog:new{ buttons = rows, width = width }
    Layout.installWrappedLabels(menu)
    Layout.attach(menu, trigger.dimen, { parents = { buttons.dimen or host.dimen } }, host)
    local slot = owner == "book" and "highlight_submenu" or owner == "clip" and "child" or "_layout_more"
    Windows.show(host, menu, slot)
end

return function(owner, parent, actions)
    return {
        id = "layout_more", text = _("More"), font_size = 18, font_bold = false,
        callback = function() show(owner, parent, actions) end,
    }
end
