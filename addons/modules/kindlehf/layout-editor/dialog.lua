local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local ButtonDialog = require("ui/widget/buttondialog")
local CheckMark = require("ui/widget/checkmark")
local RadioMark = require("ui/widget/radiomark")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local Underline = require("ui/widget/container/underlinecontainer")
local Black = require("ffi/blitbuffer").COLOR_BLACK
local Size = require("ui/size")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local Page = {}
Page.__index = Page

function Page:active()
    return self.session.dialog == self.dialog and Windows.isActive(self.dialog)
end

function Page:button(id, text, action, enabled)
    return {
        id = id, text = text, enabled = enabled ~= false,
        height = Layout.buttonHeight(), font_size = 18, font_bold = false,
        callback = function()
            if enabled == false or not self:active() then return end
            if type(action) == "string" then
                self:show(action)
            else
                action()
            end
        end,
    }
end

function Page:add(...)
    table.insert(self.rows, { ... })
end

function Page:line(id, text, action, enabled)
    local button = self:button(id, text, action, enabled)
    button.menu_style = true
    self:add(button)
    return button
end

local function glyph(name)
    local size = Screen:scaleBySize(32)
    return IconWidget:new{ icon = name, width = size, height = size }
end

-- Keep the mark and label in the same focus and gesture target.
local function prefix(button, spec)
    local first
    if spec.mark then
        local widget = spec.radio and RadioMark or CheckMark
        first = widget:new{ checked = spec.checked, enabled = spec.enabled }
    elseif spec.sample then
        first = glyph(spec.sample)
    else
        return
    end
    local container = button.label_container
    local group = HorizontalGroup:new{
        first,
        HorizontalSpan:new{ width = Size.padding.default },
        button.label_widget,
    }
    if group:getSize().w <= container.dimen.w then
        container[1] = group
        -- Invert the whole decorated label together during tap feedback.
        button.frame.radius = 0
        if spec.examples then
            local example = HorizontalGroup:new{
                group,
                HorizontalSpan:new{ width = Size.padding.large },
                glyph(spec.examples[1]), glyph(spec.examples[2]),
            }
            if example:getSize().w <= container.dimen.w then container[1] = example end
        end
    end
end

function Page:close()
    self.session.dialog = nil
    Windows.close(self.dialog)
end

function Page:back()
    if self.name == "overview" or self.name == "pinned" and self.session.pinOnly then
        if self.draft:dirty() then self:show("discard") else self:close() end
    elseif self.name == "preview" and self.arg and self.arg.menu then
        self:show("preview", { original = self.arg.original, other = self.arg.other })
    else
        self:show("overview")
    end
end

function Page:apply()
    local ok, reason = self.draft:apply()
    if ok then
        self:close()
    else
        self:show("error", reason)
    end
end

local function watchViewport(page, dialog)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local rotation = Screen:getRotationMode()
    local function resize()
        if page:active() and (Screen:getWidth() ~= w or Screen:getHeight() ~= h
                or Screen:getRotationMode() ~= rotation) then
            page:show(page.name, page.arg)
        end
    end
    local function changed()
        UIManager:unschedule(resize)
        UIManager:nextTick(resize)
    end
    dialog.onScreenResize = changed
    dialog.onSetRotationMode = changed
end

local function draw(page)
    local dialog = ButtonDialog:new{
        title = page.title, width = page.width, buttons = page.rows,
        onClose = function()
            if page:active() then page:back() end
            return true
        end,
        onCloseWidget = function(closing)
            UIManager:setDirty(nil, function() return "ui", closing:getContentSize() end)
        end,
    }
    for i, row in ipairs(page.rows) do
        for j, spec in ipairs(row) do
            local button = dialog.buttontable.buttons_layout[i][j]
            prefix(button, spec)
            if spec.selected then
                local container = button.label_container
                container[1] = Underline:new{ color = Black, padding = 0, container[1] }
            end
        end
    end
    page.dialog = dialog
    watchViewport(page, dialog)
    local session = page.session
    if not session.parent then Windows.close(session.dialog) end
    session.dialog = dialog
    Windows.show(session.parent, dialog, "_kindle_layout_editor")
    Layout.refresh.shown(dialog)
    return dialog
end

function Page:show(name, arg)
    local session = self.session
    if session.pinOnly and name == "overview" then name = "pinned" end
    local width, limit = Layout.editorWidth(session.draft.owner, name, arg)
    local page = setmetatable({
        session = session, draft = session.draft, name = name, arg = arg,
        width = width, selection_width = limit or width,
        rows = {},
    }, Page)
    session.pages[name](page, session.draft, arg)
    return draw(page)
end

return function(Draft, pages)
    function pages.reset(page, draft)
        page.title = draft.pinned and "Reset buttons and shared pin settings?" or "Reset this layout?"
        page:add(page:button("back", "Cancel", "overview"), page:button("confirm", "Reset", function()
            draft:restore(draft.defaults)
            page:show("overview")
        end))
    end

    function pages.discard(page)
        page.title = "Discard unsaved changes?"
        page:add(page:button("back", "Keep editing", "overview"),
            page:button("discard", "Discard", function() page:close() end))
    end

    function pages.error(page, draft, message)
        page.title = message or "Could not apply changes."
        page:add(page:button("back", "Back", "overview"))
    end

    local previous = {}
    return function(api, owner, title, parent)
        local session = {
            parent = parent, title = title, pages = pages,
            pinOnly = owner == "pin",
            draft = Draft.new(owner, api, previous),
        }
        local start = setmetatable({ session = session }, Page)
        return start:show("overview")
    end
end
