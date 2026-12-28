local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local ButtonDialog = require("ui/widget/buttondialog")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local Widgets = dofile(require("datastorage"):getDataDir() .. "/patches/kindlehf/layout-editor/widgets.lua")
local Page = { section = Widgets.section }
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
            if type(action) == "string" then return self:show(action) end
            action()
        end,
    }
end

function Page:add(...)
    table.insert(self.rows, { ... })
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
    if ok then return self:close() end
    self:show("error", reason)
end

local function watchViewport(page, dialog)
    local w, h, rotation = Screen:getWidth(), Screen:getHeight(), Screen:getRotationMode()
    local function resize()
        if page:active() and (Screen:getWidth() ~= w or Screen:getHeight() ~= h
                or Screen:getRotationMode() ~= rotation) then
            page.session.previewTop = nil
            page:show(page.name, page.arg)
        end
    end
    local function changed()
        UIManager:unschedule(resize)
        UIManager:nextTick(resize)
    end
    dialog.onScreenResize, dialog.onSetRotationMode = changed, changed
end

local function build(session, name, arg)
    local width, limit = Layout.editorWidth(session.draft.owner, name, arg)
    local page = setmetatable({
        session = session, draft = session.draft, name = name, arg = arg,
        width = width, selection_width = limit or width,
        rows = {}, sections = {},
    }, Page)
    session.pages[name](page, session.draft, arg)
    local dialog = ButtonDialog:new{
        title = page.title, width = page.width, buttons = page.rows, use_info_style = false,
        onClose = function()
            if page:active() then page:back() end
            return true
        end,
        onCloseWidget = function(closing)
            UIManager:setDirty(nil, function() return "ui", closing:getContentSize() end)
        end,
    }
    Widgets.decorate(page, dialog)
    page.dialog = dialog
    return page
end

-- The two versions can have different row counts. Centre the larger one,
-- then reuse its top edge so the tabs stay under the reader's finger.
local function anchorPreview(page)
    local session, arg = page.session, page.arg or {}
    if page.name ~= "preview" or arg.other or arg.menu then
        session.previewTop = nil
        return
    end
    if not session.previewTop then
        local height = page.dialog.movable[1]:getSize().h
        if page.draft:dirty() then
            local other = build(session, "preview", { original = not arg.original })
            height = math.max(height, other.dialog.movable[1]:getSize().h)
            other.dialog:free()
        end
        session.previewTop = math.max(0, math.floor((Screen:getHeight() - height) / 2))
    end
    local x = math.floor((Screen:getWidth() - page.width) / 2)
    local point = { x = x, y = session.previewTop, w = page.width, h = 0 }
    page.dialog.movable.anchor = function() return point, true end
end

function Page:show(name, arg)
    local session = self.session
    if session.pinOnly and name == "overview" then name = "pinned" end
    local page = build(session, name, arg)
    local dialog = page.dialog
    anchorPreview(page)
    watchViewport(page, dialog)
    if not session.parent then Windows.close(session.dialog) end
    session.dialog = dialog
    Windows.show(session.parent, dialog, "_kindle_layout_editor")
    Layout.refresh.shown(dialog)
    return dialog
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

    local previous = {}
    return function(api, owner, title, parent)
        local session = { parent = parent, title = title, pages = pages,
            pinOnly = owner == "pin", draft = Draft.new(owner, api, previous) }
        return setmetatable({ session = session }, Page):show("overview")
    end
end
