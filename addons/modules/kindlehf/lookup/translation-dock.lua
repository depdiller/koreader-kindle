local TextViewer = require("ui/widget/textviewer")
local ButtonTable = require("ui/widget/buttontable")
local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Size = require("ui/size")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
local Screen = Device.screen

local Dock = {}

function Dock.showActions(self, actions)
    local layouts = package.loaded.kindle_layout_actions
    local custom = layouts and layouts.custom("trans")
    local windows = custom and require("kindle_dialog_ownership")
    if custom then actions = layouts.translationMenu(self, actions) end
    local menu
    local rows = {}
    local gap = Size.margin.default
    local max_width = math.min(self.width - 2 * gap, Screen:scaleBySize(340))
    local frame_padding = 2 * (Size.border.window + Size.padding.button)
    local available = max_width - frame_padding
    local width = 0
    for _, action in ipairs(actions) do
        local item = {
            id = action.id, text = action.text, align = "left", font_size = 18, font_bold = false,
            callback = function()
                if custom and (self.child ~= menu or not windows.isActive(menu) or not windows.isActive(self)) then
                    return
                end
                UIManager:close(menu)
                action.callback()
            end,
        }
        local measured = Layout.measure(item, Layout.target())
        width = math.min(available, math.max(width, measured))
        rows[#rows + 1] = { item }
    end
    for _, row in ipairs(rows) do
        if not Layout.fit(row, width) then
            row[1].width = width
            Layout.wrapLabel(row[1], 3)
        end
    end
    menu = ButtonDialog:new{ width = width + frame_padding, buttons = rows }
    Layout.installWrappedLabels(menu)
    Layout.attachTitleMenu(menu, self.titlebar, self, Layout.textSelection(self.scroll_text_w.text_widget))
    self:showChild(menu)
end

local function fitRows(actions, width, show_separators)
    if Layout.fit(actions, width, show_separators) then return { actions } end
    local second = { table.remove(actions) }
    if #actions > 0 and Layout.fit(actions, width, show_separators) and Layout.fit(second, width, show_separators) then
        return { actions, second }
    end
    actions[#actions + 1] = second[1]
    local rows = {}
    for _, action in ipairs(actions) do
        local row = { action }
        Layout.fit(row, width, show_separators)
        rows[#rows + 1] = row
    end
    return rows
end

function Dock.rows(self, Commands, copy)
    local actions = Commands.dock(self.selected_translation, {
        selection = function() return self:selectionActions() end,
        copy = not self.selected_translation and Device:hasClipboard() and function() copy(self.context.translation) end,
        open_original = self.original_truncated and not Device:isTouchDevice() and function()
            self:showOriginal()
        end,
        close = function() self:onClose() end,
    }, _)
    for _, action in ipairs(actions) do
        action.font_size = action.font_size or 18
        action.font_bold = action.font_bold or false
        if not self.selected_translation then action.label_padding = math.ceil(Layout.target() / 4) end
    end
    local width = self.width - 2 * self.button_padding
    local layouts = package.loaded.kindle_layout_actions
    if layouts and layouts.custom(self.selected_translation and "clip" or "trans") then
        local rows = layouts.translationRows(self, actions, width, copy)
        if self.selected_translation then return fitRows(rows[1], width, true) end
        return Layout.toolbarRows(rows[1], width)
    end
    return fitRows(actions, width, self.selected_translation ~= nil)
end

function Dock.update(self)
    local group = self.frame[1]
    local dock = group[#group]
    local buttons = ButtonTable:new{
        width = self.width - 2 * self.button_padding,
        buttons = self:makeDockRows(),
        zero_sep = true,
        show_parent = self,
    }
    local dock_height = buttons:getSize().h
    if dock_height ~= dock.dimen.h and not self.selected_translation then
        buttons:free()
        UIManager:setDirty("all", self.frame_refresh_mode, self.frame.dimen)
        return TextViewer.reinit(self)
    end
    if dock_height ~= dock.dimen.h then
        -- A wrapped action row moves the centered dialog. Include the old
        -- bounds as well as the new ones queued by onShow after layout.
        UIManager:setDirty("all", self.frame_refresh_mode, self.frame.dimen:copy())
    end
    self.button_table:free()
    self.button_table = buttons
    dock[1] = buttons
    dock.dimen.h = dock_height
    group:resetLayout()
    -- FrameContainer:paintTo updates the position but retains the first
    -- painted height. The last wrapped rows need both paint and tap coverage.
    local height = self.frame:getSize().h
    if self.frame.dimen then self.frame.dimen.h = height end
    if self.movable.dimen then self.movable.dimen.h = height end
    self:onShow()
end

return Dock
