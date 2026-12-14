local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")
local Windows = { track = Ownership.track, show = Ownership.show }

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

local function notify(text)
    UIManager:show(Notification:new{ text = text })
end

-- Selection and reader, when supplied, belong to the result's originating book.
local function saveVocabularySelection(word, text, reader, selection, options)
    local notes = package.loaded.vocab_notes
    if not word or not word:find("%S") or not text or not text:find("%S") then
        notify(_("Select a word and its definition first."))
        return
    end
    if not notes then
        notify(_("Vocabulary is unavailable."))
        return
    end
    options = type(options) == "table" and options or {}
    local entry
    local source_entry = options.entry or options.source_entry
    if source_entry then
        entry = {}
        for key, value in pairs(source_entry) do entry[key] = value end
        entry.word = entry.word or word
        entry.note = text
    else
        local captured
        captured, entry = pcall(notes.capture, word, text, reader, selection)
        if not captured then
            logger.warn("Vocabulary selection could not capture its source:", entry)
            notify(_("Unable to read the definition source."))
            return
        end
    end
    local expected = options.expected
    entry.id = expected and expected.id
    entry.definition_kind = options.definition_kind or entry.definition_kind
    entry.definition_word = options.definition_word or entry.definition_word
    local saved, result = notes.saveDefinition(entry, expected)
    if saved then
        if options.on_saved then options.on_saved() end
        notify(_("Definition saved to Vocabulary."))
    elseif result == "changed_card" or result == "missing_card" then
        notify(_("This Vocabulary card changed. Reopen it before editing."))
    elseif result == "missing_source" then
        notify(_("Select text in a book to save its source."))
    else
        logger.warn("Vocabulary selection could not be saved:", result)
        notify(_("Unable to save the definition."))
    end
end

package.loaded.vocab_windows = Windows
package.loaded.vocab_selection = saveVocabularySelection
