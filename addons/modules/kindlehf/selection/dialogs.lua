local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local _ = require("gettext")
local Screen = require("device").screen
local Size = require("ui/size")
local ButtonDialog = require("ui/widget/buttondialog")
local TextViewer = require("ui/widget/textviewer")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local Dialogs = {}

function Dialogs.new(rows, width)
    local dialog = ButtonDialog:new{
        width = width,
        buttons = rows,
        getRefreshRegion = function(panel) return panel:getContentSize() end,
        onShow = function(shown)
            UIManager:setDirty(shown, function()
                return "[ui]", shown:getRefreshRegion()
            end)
        end,
        onCloseWidget = function(closing)
            UIManager:setDirty(nil, function()
                return "ui", closing:getRefreshRegion()
            end)
        end,
    }
    Layout.installWrappedLabels(dialog)
    return dialog
end

local function allowNewSelection(highlight, dialog)
    local onGesture = dialog.onGesture
    function dialog:onGesture(ges)
        if not Windows.isActive(self) then return true end
        if ges.ges == "hold" and self.dimen and ges.pos:notIntersectWith(self.dimen) then
            local panel = highlight.highlight_dialog
            if panel and (panel == self or ges.pos:notIntersectWith(panel:getContentSize())) then
                highlight:onClose()
                return highlight.ui:handleEvent(Event:new("Gesture", ges))
            end
        end
        return onGesture(self, ges)
    end
end

local function bindVisibleActions(highlight, dialog)
    local reader = highlight.ui
    local document = reader and reader.document
    local function guard(run)
        if not run then return end
        return function(...)
            if reader and (reader._kindle_closing_document or reader.document ~= document) then return end
            if Windows.isActive(dialog) then return run(...) end
        end
    end
    local layout = dialog.buttontable and dialog.buttontable.buttons_layout
    for i, row in ipairs(dialog.buttons) do
        for j, button in ipairs(row) do
            button.callback = guard(button.callback)
            button.hold_callback = guard(button.hold_callback)
            -- ButtonTable copies the hold handler. Preserve any per-button hook.
            local rendered = layout and layout[i] and layout[i][j]
            if rendered then rendered.hold_callback = guard(rendered.hold_callback) end
        end
    end
end

function Dialogs.show(highlight, index, dialog)
    dialog.movable.anchor = function() return highlight:_getHighlightAnchor(dialog, index) end
    if highlight.ui and highlight.ui.paging and highlight.document.is_pdf then Layout.refresh.menu(dialog) end
    local close = dialog.onCloseWidget
    function dialog:onCloseWidget()
        if highlight.highlight_dialog == self then
            highlight.highlight_dialog = nil
            highlight:clear()
        end
        close(self)
    end
    bindVisibleActions(highlight, dialog)
    highlight.highlight_dialog = dialog
    allowNewSelection(highlight, dialog)
    Layout.dismissOnViewportChange(dialog)
    -- Book note may later adopt this panel. Keep the selection reference
    -- independent of the window owner so that reparenting cannot clear it.
    local ok, err = pcall(Windows.show, highlight.ui, dialog)
    if not ok then
        if highlight.highlight_dialog == dialog and not UIManager:isWidgetShown(dialog) then
            highlight.highlight_dialog = nil
        end
        error(err, 0)
    end
end

function Dialogs.submenu(highlight, parent, dialog, position, use_backdrop)
    function dialog:onClose()
        if not Windows.isActive(self) then return true end
        if use_backdrop then
            Windows.close(self)
        else
            highlight:onClose()
        end
        return true
    end
    function dialog:onTapClose(arg, ges)
        if not Windows.isActive(self) then return true end
        if not ges.pos:intersectWith(self:getContentSize()) then
            if not use_backdrop and ges.pos:intersectWith(parent:getContentSize()) then
                Windows.close(self)
            else
                self:onClose()
            end
            return true
        end
    end
    bindVisibleActions(highlight, dialog)
    Layout.attachAt(dialog, position, use_backdrop)
    if not use_backdrop then allowNewSelection(highlight, dialog) end
    Windows.show(parent, dialog, "highlight_submenu")
end

function Dialogs.fullName(owner, text, run)
    local height = Layout.buttonHeight()
    local viewer
    viewer = TextViewer:new{
        title = _("Action"),
        width = Screen:getWidth() - 2 * (Layout.selectionSideMargin() + Size.border.window),
        text = text,
        justified = false,
        show_menu = false,
        buttons_table = { {
            {
                id = "close_full_action", text = _("Close"), height = height,
                callback = function() viewer:onClose() end,
            },
            { id = "run_full_action", text = _("Run"), height = height, callback = function()
                if Windows.isActive(viewer) then run() end
            end },
        } },
    }
    Layout.dismissOnViewportChange(viewer)
    Windows.show(owner, viewer, "highlight_submenu")
end

return Dialogs
