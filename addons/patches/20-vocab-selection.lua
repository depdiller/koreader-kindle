local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")
local Windows = { track = Ownership.track, show = Ownership.show, confirm = Ownership.confirm }

function Windows.showTextMenu(viewer, extra_actions, slot)
    if UIManager:getTopmostVisibleWidget() ~= viewer then return end
    TextViewer.onShowMenu(viewer)
    local menu = UIManager:getTopmostVisibleWidget()
    if getmetatable(menu) ~= ButtonDialog then return end
    -- The native first action replaces the menu with a font-size editor.
    local font_size = menu.buttons[1][1]
    local open_font_size = font_size.callback
    font_size.id = "font_size"
    font_size.callback = function()
        open_font_size()
        local editor = UIManager:getTopmostVisibleWidget()
        if getmetatable(editor) == require("ui/widget/spinwidget") then
            Windows.track(viewer, editor)
        end
    end
    local height = Layout.buttonHeight()
    for _, row in ipairs(menu.buttons) do
        local action = row[1]
        if slot and action.checked_func then
            local changeSetting = action.callback
            action.callback = function()
                UIManager:close(menu)
                changeSetting()
            end
        end
        action.font_size = 18
        action.font_bold = false
        action.height = height
    end
    for _, action in ipairs(extra_actions or {}) do
        table.insert(menu.buttons, {{
            id = action.id, text = action.text, align = "left",
            font_size = 18, font_bold = false, height = height,
            callback = function()
                UIManager:close(menu)
                action.callback()
            end,
        }})
    end
    menu.layout = nil -- Rebuild focus from the updated button table.
    menu:reinit()
    if viewer.titlebar.left_button then
        Layout.attachTitleMenu(menu, viewer.titlebar, viewer)
    end
    Windows.track(viewer, menu, slot)
end

function Windows.attachTextMenu(viewer, extra_action)
    function viewer:onShowMenu()
        Windows.showTextMenu(self, extra_action and { extra_action })
    end
end

local saveDefinition = dofile(require("datastorage"):getDataDir() .. "/patches/kindlehf/vocabulary/save-definition.lua")

local function report(status, message, detail)
    if status == "invalid" then
        message = _("Select a word and its definition first.")
    elseif status == "unavailable" then
        message = _("Vocabulary is unavailable.")
    elseif status == "capture_error" then
        logger.warn("Vocabulary selection could not capture its source:", detail)
        message = _("Unable to read the definition source.")
    elseif status == "saved" then
        message = message or _("Definition saved to Vocabulary.")
    elseif status == "conflict" then
        message = _("This Vocabulary card changed. Reopen it before editing.")
    elseif status == "missing_source" then
        message = _("Select text in a book to save its source.")
    elseif status == "write_error" then
        logger.warn("Vocabulary selection could not be saved:", detail)
        message = message or _("Unable to save the definition.")
    elseif status == "read_error" then
        logger.warn("Vocabulary selection could not read saved cards:", detail)
        message = message or _("Unable to read Vocabulary.")
    elseif status == "not_shown" then
        message = T(_("Unable to open the saved cards for %1."), detail)
    end
    UIManager:show(Notification:new{ text = message })
end

local function preview(dialog, text)
    local viewer = TextViewer:new{
        title = _("New definition"), text = text, justified = false,
        text_type = "lookup",
    }
    Windows.attachTextMenu(viewer)
    Windows.show(dialog, viewer)
end

-- Selection and reader, when supplied, belong to the result's originating book.
local function saveVocabularySelection(word, text, reader, selection, options)
    return saveDefinition(word, text, reader, selection, options, {
        notes = package.loaded.vocab_notes, compare = package.loaded.vocab_compare,
        active = Ownership.isActive, close = function(dialog) UIManager:close(dialog) end,
        report = report, preview = preview,
    })
end

package.loaded.vocab_windows = Windows
package.loaded.vocab_selection = saveVocabularySelection
